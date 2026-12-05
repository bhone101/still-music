package com.stillmusic.player

import android.content.Context
import android.net.Uri
import android.provider.OpenableColumns
import androidx.annotation.Keep
import androidx.media3.common.C
import androidx.media3.datasource.BaseDataSource
import androidx.media3.datasource.DataSource
import androidx.media3.datasource.DataSpec
import androidx.media3.datasource.DefaultDataSource
import androidx.media3.datasource.TransferListener
import java.io.EOFException
import java.io.IOException
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.Locale

@Keep
internal object NativeAudio {
    val available = runCatching { System.loadLibrary("still_audio") }.isSuccess
    private val extensions = setOf("ape", "wv", "wavpack", "caf")
    val playbackExtensions get() = if (available) extensions else emptySet()
    fun isSupportedExtension(extension: String) = extension in playbackExtensions

    private external fun open(fd: Int): Long
    private external fun info(handle: Long): LongArray
    private external fun tag(handle: Long, name: String): ByteArray?
    private external fun read(handle: Long, buffer: ByteArray, offset: Int, count: Int): Int
    private external fun seek(handle: Long, frame: Long): Long
    private external fun close(handle: Long)

    class Reader(context: Context, uri: Uri) : AutoCloseable {
        private var handle = 0L
        private val info: LongArray

        init {
            if (!available) throw IOException("The offline decoder is unavailable")
            handle = context.contentResolver.openFileDescriptor(uri, "r")?.use { open(it.fd) }
                ?: throw IOException("Could not open the file")
            try { info = NativeAudio.info(handle) }
            catch (e: Exception) { close(); throw e }
        }

        val sampleRate get() = info[0].toInt()
        val channels get() = info[1].toInt()
        val frames get() = info[2]
        val bitDepth get() = info[3].toInt()
        val bitrate get() = info[4].coerceAtMost(Int.MAX_VALUE.toLong()).toInt()
        fun read(buffer: ByteArray, offset: Int, length: Int) = read(handle, buffer, offset, length)
        fun measureFrames(): Long {
            val buffer = ByteArray(64 * 1024)
            var bytes = 0L
            while (true) {
                if (Thread.currentThread().isInterrupted) throw java.io.InterruptedIOException()
                val count = read(buffer, 0, buffer.size)
                if (count < 0) return bytes / (channels * 2)
                bytes += count
            }
        }
        fun seek(frame: Long) = seek(handle, frame)
        fun tag(name: String) = tag(handle, name)?.toString(Charsets.UTF_8).orEmpty()
        override fun close() {
            if (handle != 0L) NativeAudio.close(handle)
            handle = 0
        }
    }

    fun metadata(context: Context, song: Song): Song = try {
        Reader(context, Uri.parse(song.id)).use { reader ->
            song.copy(title = reader.tag("title").ifBlank { song.title }, artist = reader.tag("artist").ifBlank { song.artist },
                album = reader.tag("album").ifBlank { song.album }, albumArtist = reader.tag("album_artist").ifBlank { song.albumArtist },
                composer = reader.tag("composer").ifBlank { song.composer }, genre = reader.tag("genre").ifBlank { song.genre },
                sampleRate = reader.sampleRate, bits = reader.bitDepth, bitrate = reader.bitrate,
                duration = if (reader.frames > 0) reader.frames * 1000 / reader.sampleRate else song.duration)
        }
    } catch (_: IOException) { song } catch (_: SecurityException) { song }
}

/** Decodes only the extra formats. All existing sources still use the normal Media3 path. */
@androidx.annotation.OptIn(androidx.media3.common.util.UnstableApi::class)
internal class StillDataSource(private val context: Context) : DataSource {
    private val listeners = mutableListOf<TransferListener>()
    private var source: DataSource? = null
    override fun addTransferListener(transferListener: TransferListener) {
        if (transferListener !in listeners) listeners += transferListener
        source?.addTransferListener(transferListener)
    }
    override fun open(dataSpec: DataSpec): Long {
        val uri = dataSpec.uri
        val pathName = uri.lastPathSegment.orEmpty()
        fun isExtra(name: String) = NativeAudio.isSupportedExtension(name.substringAfterLast('.', "").lowercase(Locale.ROOT))
        val extra = NativeAudio.available && uri.scheme == "content" && (isExtra(pathName) || runCatching {
            context.contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use {
                it.moveToFirst() && isExtra(it.getString(0).orEmpty())
            } == true
        }.getOrDefault(false))
        val chosen = if (extra) DecodedPcmSource(context) else DefaultDataSource.Factory(context).createDataSource()
        listeners.forEach(chosen::addTransferListener)
        source = chosen
        return try { chosen.open(dataSpec) } catch (e: Exception) { close(); throw e }
    }
    override fun getUri() = source?.uri
    override fun getResponseHeaders() = source?.responseHeaders.orEmpty()
    override fun read(buffer: ByteArray, offset: Int, length: Int) = checkNotNull(source).read(buffer, offset, length)
    override fun close() { val active = source; source = null; active?.close() }
}

/** Presents a seekable RF64 PCM stream to Media3, decoding bounded blocks on demand. */
@androidx.annotation.OptIn(androidx.media3.common.util.UnstableApi::class)
private class DecodedPcmSource(private val context: Context) : BaseDataSource(false) {
    private var reader: NativeAudio.Reader? = null
    private var uri: Uri? = null
    private var started = false
    private var position = 0L
    private var remaining = 0L
    private lateinit var header: ByteArray

    override fun open(dataSpec: DataSpec): Long {
        transferInitializing(dataSpec)
        var input = NativeAudio.Reader(context, dataSpec.uri)
        reader = input
        try {
            val channels = input.channels
            val bytesPerFrame = channels * 2
            val frames = if (input.frames > 0) input.frames else {
                val count = input.measureFrames()
                input.close()
                input = NativeAudio.Reader(context, dataSpec.uri)
                reader = input
                count
            }
            if (frames <= 0) throw IOException("No audio frames were decoded")
            val audioBytes = Math.multiplyExact(frames, bytesPerFrame.toLong())
            header = waveHeader(channels, input.sampleRate, frames, audioBytes)
            val size = audioBytes + header.size
            position = dataSpec.position
            if (position > size) throw EOFException("Seek past the end of the audio")
            val pcmStart = (position - header.size).coerceAtLeast(0)
            var discard = pcmStart
            if (pcmStart > 0 && position < size) {
                val frame = input.seek(pcmStart / bytesPerFrame)
                if (frame in 0..(pcmStart / bytesPerFrame)) discard -= frame * bytesPerFrame
                else {
                    input.close()
                    input = NativeAudio.Reader(context, dataSpec.uri)
                    reader = input
                }
                val buffer = ByteArray(32768)
                while (discard > 0) {
                    if (Thread.currentThread().isInterrupted) throw java.io.InterruptedIOException()
                    val count = input.read(buffer, 0, minOf(buffer.size.toLong(), discard).toInt())
                    if (count < 0) throw EOFException("Audio ended while seeking")
                    discard -= count
                }
            }
            val available = size - position
            remaining = if (dataSpec.length == C.LENGTH_UNSET.toLong()) available else minOf(dataSpec.length, available)
            uri = dataSpec.uri
            started = true
            transferStarted(dataSpec)
            return remaining
        } catch (e: Exception) { close(); throw e }
    }
    override fun getUri() = uri
    override fun read(buffer: ByteArray, offset: Int, length: Int): Int {
        if (length == 0) return 0
        if (remaining == 0L) return C.RESULT_END_OF_INPUT
        val count = if (position < header.size) {
            minOf(length.toLong(), remaining, header.size - position).toInt().also {
                header.copyInto(buffer, offset, position.toInt(), position.toInt() + it)
            }
        } else checkNotNull(reader).read(buffer, offset, minOf(length.toLong(), remaining).toInt())
        if (count < 0) throw EOFException("Audio ended before the declared duration")
        position += count
        remaining -= count
        bytesTransferred(count)
        return count
    }
    override fun close() {
        reader?.close()
        reader = null
        uri = null
        if (started) { started = false; transferEnded() }
    }
}

internal fun waveHeader(channels: Int, sampleRate: Int, frames: Long, size: Long): ByteArray {
    val large = size > 0xffffffffL - 36
    val out = ByteBuffer.allocate(if (large) 80 else 44).order(ByteOrder.LITTLE_ENDIAN)
    fun marker(value: String) { out.put(value.toByteArray(Charsets.US_ASCII)) }
    marker(if (large) "RF64" else "RIFF"); out.putInt(if (large) -1 else (size + 36).toInt()); marker("WAVE")
    if (large) {
        marker("ds64"); out.putInt(28); out.putLong(size + 72); out.putLong(size); out.putLong(frames); out.putInt(0)
    }
    marker("fmt "); out.putInt(16); out.putShort(1); out.putShort(channels.toShort())
    out.putInt(sampleRate); out.putInt(sampleRate * channels * 2); out.putShort((channels * 2).toShort()); out.putShort(16)
    marker("data"); out.putInt(if (large) -1 else size.toInt())
    return out.array()
}
