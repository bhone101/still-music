package com.stillmusic.player

import android.content.Context
import android.os.Bundle
import androidx.media3.common.C
import androidx.media3.common.audio.AudioProcessor.AudioFormat
import androidx.media3.common.audio.BaseAudioProcessor
import java.nio.ByteBuffer
import kotlin.math.*

internal val eqFrequencies = listOf(32, 64, 125, 250, 500, 1000, 2000, 4000, 8000, 16000)
internal val eqPresets = linkedMapOf(
    "Flat" to List(10) { 0f },
    "Bass Boost" to listOf(6, 5, 4, 2, 0, 0, 0, 0, 0, 0).map(Int::toFloat),
    "Treble Boost" to listOf(0, 0, 0, 0, 0, 0, 1, 3, 4, 5).map(Int::toFloat),
    "Vocal" to listOf(-2, -2, -1, 0, 2, 4, 4, 2, 0, -1).map(Int::toFloat),
    "V-shaped" to listOf(5, 4, 3, 0, -2, -2, 0, 2, 4, 5).map(Int::toFloat),
    "Softer highs" to listOf(0, 0, 0, 0, 0, 0, -1, -2, -4, -5).map(Int::toFloat)
)

data class AudioEffects(val enabled: Boolean = false, val mono: Boolean = false,
    val bands: List<Float> = List(10) { 0f }, val automatic: Boolean = true, val preamp: Float = 0f) {
    internal fun bundle() = Bundle().apply {
        putBoolean("eq", enabled); putBoolean("mono", mono)
        putFloatArray("bands", bands.toFloatArray()); putBoolean("auto", automatic); putFloat("preamp", preamp)
    }
    internal fun gain(sampleRate: Int): Float = if (automatic) {
        -(bands.filterIndexed { i, _ -> eqFrequencies[i] < sampleRate / 2.0 }.maxOrNull() ?: 0f).coerceAtLeast(0f)
    } else preamp

    companion object {
        internal fun from(bundle: Bundle?) = if (bundle == null) AudioEffects() else AudioEffects(
            bundle.getBoolean("eq"), bundle.getBoolean("mono"), sanitize(bundle.getFloatArray("bands")?.toList()),
            bundle.getBoolean("auto", true), sanitizeGain(bundle.getFloat("preamp")))
        internal fun read(context: Context): AudioEffects {
            val prefs = context.getSharedPreferences("still-effects", Context.MODE_PRIVATE)
            return AudioEffects(prefs.getBoolean("eq", false), prefs.getBoolean("mono", false),
                sanitize(prefs.getString("bands", null)?.split(',')?.map { it.toFloatOrNull() ?: 0f }),
                prefs.getBoolean("auto", true), sanitizeGain(prefs.getFloat("preamp", 0f)))
        }
        private fun sanitize(values: List<Float>?) = values?.takeIf { it.size == 10 }?.map(::sanitizeGain) ?: List(10) { 0f }
        private fun sanitizeGain(value: Float) = if (value.isFinite()) value.coerceIn(-12f, 12f) else 0f
    }
    internal fun save(context: Context) {
        context.getSharedPreferences("still-effects", Context.MODE_PRIVATE).edit()
            .putBoolean("eq", enabled).putBoolean("mono", mono).putString("bands", bands.joinToString(","))
            .putBoolean("auto", automatic).putFloat("preamp", preamp).apply()
    }
}

@androidx.annotation.OptIn(androidx.media3.common.util.UnstableApi::class)
internal class EffectsProcessor : BaseAudioProcessor() {
    @Volatile var settings = AudioEffects()
    private var applied: AudioEffects? = null
    private var filters = emptyArray<List<Biquad>>()
    private var amplitude = 1.0
    private var previousFilters = emptyArray<List<Biquad>>()
    private var previousAmplitude = 1.0
    private var previous: AudioEffects? = null
    private var fadeFrames = 0

    override fun onConfigure(inputAudioFormat: AudioFormat): AudioFormat =
        if (inputAudioFormat.encoding == C.ENCODING_PCM_16BIT) inputAudioFormat else AudioFormat.NOT_SET

    override fun onFlush() { applied = null; previous = null; fadeFrames = 0 }

    private fun applySettings(config: AudioEffects) {
        previous = applied
        previousFilters = filters
        previousAmplitude = amplitude
        fadeFrames = if (applied == null) 0 else FADE_FRAMES
        filters = Array(inputAudioFormat.channelCount) {
            if (!config.enabled) emptyList() else eqFrequencies.mapIndexedNotNull { index, frequency ->
                val gain = config.bands[index]
                if (gain == 0f || frequency >= inputAudioFormat.sampleRate / 2.0) null
                else Biquad(frequency, inputAudioFormat.sampleRate, gain)
            }
        }
        amplitude = if (config.enabled) 10.0.pow(config.gain(inputAudioFormat.sampleRate) / 20.0) else 1.0
        applied = config
    }

    override fun queueInput(inputBuffer: ByteBuffer) {
        // Media3 polls with its shared empty buffer before the first decoded packet.
        if (!inputBuffer.hasRemaining()) return

        val config = settings
        if (applied != config && fadeFrames == 0) applySettings(config)
        val current = checkNotNull(applied)
        val output = replaceOutputBuffer(inputBuffer.remaining())
        if (fadeFrames == 0 && !current.mono && amplitude == 1.0 && filters.first().isEmpty()) {
            output.put(inputBuffer).flip()
            return
        }

        val channels = inputAudioFormat.channelCount
        val frame = DoubleArray(channels)
        while (inputBuffer.remaining() >= channels * 2) {
            var sum = 0.0
            for (i in frame.indices) { frame[i] = inputBuffer.short.toDouble(); sum += frame[i] }
            val mean = sum / channels
            for (i in frame.indices) {
                var value = (if (current.mono) mean else frame[i]) * amplitude
                for (filter in filters[i]) value = filter.process(value)
                if (fadeFrames > 0) {
                    var old = (if (previous?.mono == true) mean else frame[i]) * previousAmplitude
                    for (filter in previousFilters[i]) old = filter.process(old)
                    value += (old - value) * fadeFrames / FADE_FRAMES
                }
                output.putShort(value.roundToInt().coerceIn(Short.MIN_VALUE.toInt(), Short.MAX_VALUE.toInt()).toShort())
            }
            if (fadeFrames > 0) fadeFrames--
        }
        inputBuffer.position(inputBuffer.limit())
        output.flip()
    }

    private class Biquad(frequency: Int, sampleRate: Int, gain: Float) {
        private val a = 10.0.pow(gain / 40.0)
        private val omega = 2 * PI * frequency / sampleRate
        private val alpha = sin(omega) / (2 * 1.4)
        private val denominator = 1 + alpha / a
        private val b0 = (1 + alpha * a) / denominator
        private val b1 = -2 * cos(omega) / denominator
        private val b2 = (1 - alpha * a) / denominator
        private val a2 = (1 - alpha / a) / denominator
        private var z1 = 0.0
        private var z2 = 0.0
        fun process(input: Double): Double {
            val output = b0 * input + z1
            z1 = b1 * (input - output) + z2
            z2 = b2 * input - a2 * output
            return output
        }
    }

    private companion object { const val FADE_FRAMES = 256 }
}
