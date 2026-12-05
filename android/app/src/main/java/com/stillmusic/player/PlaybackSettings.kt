package com.stillmusic.player

import androidx.compose.foundation.layout.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import kotlin.math.roundToInt

@Composable internal fun PlaybackSettings(state: PlaybackState, player: PlaybackModel) {
    val settings = state.effects
    var draft by remember { mutableStateOf<AudioEffects?>(null) }
    val displayed = draft ?: settings
    var expanded by remember { mutableStateOf(false) }
    fun update(config: AudioEffects) { draft = config; player.effects(config) }
    LaunchedEffect(settings) { if (draft == settings) draft = null }
    Text("Playback", style = MaterialTheme.typography.labelLarge, modifier = Modifier.padding(top = 20.dp))
    SettingSwitch("Mono audio", displayed.mono, state.connected) { update(displayed.copy(mono = it)) }
    SettingSwitch("10-band equalizer", displayed.enabled, state.connected) { update(displayed.copy(enabled = it)) }
    if (displayed.enabled) {
        val preset = eqPresets.entries.firstOrNull { it.value == displayed.bands }?.key ?: "Custom"
        Row(verticalAlignment = Alignment.CenterVertically) {
            Box(Modifier.weight(1f)) {
                TextButton(onClick = { expanded = true }) { Text("Preset · $preset") }
                DropdownMenu(expanded, { expanded = false }) {
                    eqPresets.forEach { (name, bands) ->
                        DropdownMenuItem(text = { Text(name) }, onClick = {
                            expanded = false
                            update(displayed.copy(bands = bands))
                        })
                    }
                }
            }
            TextButton(onClick = { update(displayed.copy(bands = List(10) { 0f }, preamp = 0f, automatic = true)) }) { Text("Reset") }
        }
        SettingSwitch("Automatic preamp", displayed.automatic, state.connected) { update(displayed.copy(automatic = it)) }
        if (!displayed.automatic) GainSlider("Preamp", displayed.preamp) { update(displayed.copy(preamp = it)) }
        else Text("Automatic preamp reduces gain by the largest active boost.", style = MaterialTheme.typography.bodySmall)
        displayed.bands.forEachIndexed { index, gain ->
            val frequency = eqFrequencies[index]
            GainSlider(if (frequency < 1000) "$frequency Hz" else "${frequency / 1000} kHz", gain) {
                update(displayed.copy(bands = displayed.bands.toMutableList().apply { set(index, it) }))
            }
        }
    }
}

@Composable private fun SettingSwitch(label: String, checked: Boolean, enabled: Boolean, change: (Boolean) -> Unit) {
    Row(Modifier.fillMaxWidth().heightIn(min = 52.dp), verticalAlignment = Alignment.CenterVertically) {
        Text(label, Modifier.weight(1f))
        Switch(checked, change, enabled = enabled, modifier = Modifier.padding(start = 8.dp)
            .semantics { contentDescription = label })
    }
}

@Composable private fun GainSlider(label: String, gain: Float, change: (Float) -> Unit) {
    var dragging by remember { mutableStateOf<Float?>(null) }
    Text("$label · ${(dragging ?: gain).roundToInt()} dB", style = MaterialTheme.typography.bodyMedium)
    Slider(gain, onValueChange = { dragging = it; change(it.roundToInt().toFloat()) },
        onValueChangeFinished = { dragging = null }, valueRange = -12f..12f, steps = 23,
        modifier = Modifier.semantics { contentDescription = label })
}
