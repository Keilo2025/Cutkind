// SPDX-License-Identifier: GPL-3.0-or-later
package org.cutkind.editor

import androidx.compose.foundation.layout.*
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import kotlin.math.roundToInt

@Composable
fun MixerPanel(editor: Editor, close: () -> Unit) {
    val project = editor.timeline
    var mix by remember { mutableStateOf(project.mixer ?: Mixer()) }
    val lanes = remember(project) {
        val ids = project.clips.filter { it.hasAudio }.map { it.track }.toSet() + mix.tracks.keys
        project.tracks.filter { it.id in ids }
    }
    if (lanes.isEmpty()) return
    var lane by remember {
        val selected = project.clips.find { it.id == editor.selected }?.track
        mutableStateOf(lanes.firstOrNull { it.id == selected } ?: lanes.first())
    }
    val track = mix.tracks[lane.id] ?: TrackMix()
    fun update(value: TrackMix) { mix = mix.copy(tracks = mix.tracks + (lane.id to value)) }
    var frame by remember { mutableIntStateOf(editor.frame) }
    var key by remember(lane, frame) { mutableIntStateOf(track.automation(frame).roundToInt()) }
    Sheet("Audio mixer", close) {
        Choices("Track", lanes.map(project::label), project.label(lane)) { label ->
            lane = lanes.first { project.label(it) == label }
        }
        Choices("Submix bus", TrackMix.buses.map { it.replaceFirstChar(Char::uppercase) },
            track.bus.replaceFirstChar(Char::uppercase)) { update(track.copy(bus = it.lowercase())) }
        Adjust("Track volume", track.volume, 0..100, "%") { update(track.copy(volume = it)) }
        Adjust("Fade in", track.fadeIn, 0..300, " fr") { update(track.copy(fadeIn = it)) }
        Adjust("Fade out", track.fadeOut, 0..300, " fr") { update(track.copy(fadeOut = it)) }
        Text("Volume keyframes", color = Rose)
        Adjust("Frame", frame, 0..maxOf(project.duration - 1, frame)) { frame = it }
        Adjust("Keyframe volume", key, 0..100, "%") { key = it }
        TextButton({
            val keys = track.keys.filterNot { it.frame == frame } + VolumeKey(frame, key)
            update(track.copy(keys = keys.sortedBy { it.frame }))
        }) { Text("Set key") }
        for (point in track.keys) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                TextButton({ frame = point.frame; key = point.volume }, Modifier.weight(1f)) {
                    Text("Frame ${point.frame} · ${point.volume}%")
                }
                IconButton({ update(track.copy(keys = track.keys - point)) }) {
                    Icon(Icons.Rounded.Delete, "Remove key at frame ${point.frame}")
                }
            }
        }
        Text("Cleanup", color = Rose)
        Adjust("Noise reduction", track.noise, 0..100, "%") { update(track.copy(noise = it)) }
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text("Speech cleanup", Modifier.weight(1f))
            Switch(track.speech, { update(track.copy(speech = it)) })
        }
        Text("Reduce noise in quiet sections. Speech cleanup also compresses loud speech.", color = Soft)
        TextButton({ update(TrackMix()); key = 100 }) { Text("Reset track") }
        Text("Shared submix levels", color = Rose)
        Adjust("Dialogue", mix.dialogue, 0..100, "%") { mix = mix.copy(dialogue = it) }
        Adjust("Music", mix.music, 0..100, "%") { mix = mix.copy(music = it) }
        Adjust("Effects", mix.effects, 0..100, "%") { mix = mix.copy(effects = it) }
        Adjust("Duck music by", mix.duck, 0..100, "%") { mix = mix.copy(duck = it) }
        Text("Dialogue activity lowers all tracks routed to Music.", color = Soft)
        Action("Apply", Icons.Rounded.Check, true) {
            close()
            editor.edit { withMixer(mix) }
        }
    }
}
