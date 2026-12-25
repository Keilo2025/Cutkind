// SPDX-License-Identifier: GPL-3.0-or-later
package org.cutkind.editor

import androidx.compose.foundation.layout.*
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import java.util.UUID
import kotlin.math.roundToInt
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json

@Composable
internal fun SpeedPanel(editor: Editor, clip: Clip, close: () -> Unit) {
    val original = remember(clip) { clip.originalTiming }
    val offset = (editor.frame - clip.start).coerceIn(0, clip.frames - 1)
    val here = clip.timing?.let { it.sourceAt(clip.first + offset) - it.sourceStart } ?: offset
    var saved by rememberSaveable(clip.id) { mutableStateOf(Json.encodeToString(original)) }
    val draft = remember(saved) { Json.decodeFromString<Timing>(saved) }
    fun update(value: Timing) { saved = Json.encodeToString(value) }
    var frame by rememberSaveable(clip.id) { mutableIntStateOf(here) }
    var speed by rememberSaveable(clip.id, frame) { mutableIntStateOf(draft.speedAt(frame.toDouble()).roundToInt()) }
    var length by rememberSaveable(clip.id) { mutableIntStateOf(draft.freeze?.frames ?: FPS) }
    val existing = draft.keys.find { it.frame == frame }
    Sheet("Speed & freeze", close) {
        Text("Set keys along the original trim. A single key changes the whole clip.", color = Soft)
        Adjust("Source frame", frame, 0..draft.sourceFrames) { frame = it }
        Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            TextButton({ frame = 0 }) { Text("Start") }
            TextButton({ frame = here }) { Text("Playhead") }
            TextButton({ frame = draft.sourceFrames }) { Text("End") }
        }
        if (draft.keys.isNotEmpty()) {
            Choices(draft.keys, existing, { "${it?.frame} · ${it?.speed}%" }) { if (it != null) frame = it.frame }
        }
        Adjust("Speed", speed, 25..400, "%") { speed = it }
        if (draft.keys.size < 64 || existing != null) {
            Action(if (existing == null) "Add key" else "Update key", Icons.Rounded.Speed) {
                update(draft.withKey(SpeedKey(frame, speed)))
            }
        } else Text("Remove a key before adding another.", color = Rose)
        if (existing != null) TextButton({
            update(draft.copy(keys = draft.keys - existing))
        }) { Text("Remove key") }
        HorizontalDivider()
        val hold = draft.freeze
        if (hold != null) {
            Text("Freeze at frame ${hold.frame} · ${hold.frames} frames")
            TextButton({ frame = hold.frame; length = hold.frames }) { Text("Go to freeze") }
        }
        Adjust("Freeze length", length, 0..300, " frames") { length = it }
        if (frame < draft.sourceFrames && length > 0) {
            Action(if (hold == null) "Add freeze" else "Update freeze", Icons.Rounded.Pause) {
                update(draft.copy(freeze = Freeze(frame, length)))
            }
        } else if (frame == draft.sourceFrames) Text("Choose a frame before the end to freeze.", color = Soft)
        if (hold != null) TextButton({ update(draft.copy(freeze = null)) }) { Text("Remove freeze") }
        HorizontalDivider()
        TextButton({
            update(draft.copy(keys = emptyList(), freeze = null))
            speed = 100
            length = FPS
        }) { Text("Reset timing") }
        val proposed = remember(draft, length == 0) {
            runCatching { editor.timeline.retime(clip, draft.keys, draft.freeze.takeIf { length > 0 }) }
        }
        val next = proposed.getOrNull()
        if (next != null) {
            val result = next.clips.first { it.id == clip.id }
            Text("Clip length · ${result.frames} frames", color = Soft)
            Action("Apply", Icons.Rounded.Check, true) {
                close()
                editor.edit(at = editor.frame.coerceIn(result.start, result.end - 1)) { next }
            }
        } else Text(proposed.exceptionOrNull()?.message.orEmpty(), color = Rose)
    }
}

@Composable
internal fun MarkerPanel(editor: Editor, close: () -> Unit) {
    val at = editor.frame
    val project = editor.timeline
    var bpm by rememberSaveable { mutableIntStateOf(120) }
    Sheet("Beat & marker alignment", close) {
        Text("${project.markers.size} markers · playhead ${timecode(at)}", color = Soft)
        Action(if (at in project.markers) "Remove marker" else "Add marker", Icons.Rounded.Flag) {
            close()
            editor.edit { toggleMarker(at) }
        }
        Adjust("Tempo", bpm, 30..300, " BPM") { bpm = it }
        Action("Add beats from playhead", Icons.Rounded.GraphicEq, true) {
            close()
            editor.edit { addBeats(at, bpm) }
        }
        project.nearestMarker(at)?.let { target ->
            Action("Jump to ${timecode(target)}", Icons.Rounded.MyLocation) { close(); editor.seek(target) }
        }
        editor.clip?.takeUnless { it.audioOnly }?.let { clip ->
            project.nearestMarker(at, clip)?.let { target ->
                Action("Split at ${timecode(target)}", Icons.Rounded.ContentCut) { close(); editor.split(target) }
            }
        }
        if (project.markers.isNotEmpty()) {
            TextButton({ close(); editor.edit { copy(markers = emptyList()) } }) { Text("Clear markers") }
        }
    }
}

@Composable
private fun Interval(start: Int, end: Int, duration: Int, change: (Int, Int) -> Unit) {
    Adjust("Start", start, 0 until end) { change(it, end) }
    Adjust("End (exclusive)", end, start + 1..maxOf(end, duration)) { change(start, it) }
}

@Composable
internal fun TitlePanel(editor: Editor, close: () -> Unit) {
    val timeline = editor.timeline
    val at = editor.frame
    val titles = timeline.titles
    val active = titles.firstOrNull { at in it.start until it.end }
    val next = titles.firstOrNull { it.start > at }?.start ?: timeline.duration
    fun fresh() = Title(at, minOf(at + 90, timeline.duration, next), "", Title.styles.getValue("Headline"))
    var saved by rememberSaveable {
        mutableStateOf(Json.encodeToString(active ?: fresh()))
    }
    val title = remember(saved) { Json.decodeFromString<Title>(saved) }
    fun update(value: Title) { saved = Json.encodeToString(value) }
    val index = titles.indexOfFirst { it.id == title.id }
    val styles = Title.styles + ("Caption format" to timeline.captions.format)
    Sheet("Titles", close) {
        if (titles.isNotEmpty()) {
            Choices(titles, titles.getOrNull(index), { "${it?.start} · ${it?.text?.take(18)}" }) { it?.let(::update) }
            if (active == null) Row {
                TextButton({ update(fresh()) }) { Text("New title") }
                TextButton({ update(fresh().copy(format = title.format)) }) { Text("Reuse style at playhead") }
            }
        }
        OutlinedTextField(title.text, { update(title.copy(text = it.take(500))) }, Modifier.fillMaxWidth(),
            maxLines = 4, label = { Text("Title text") })
        Choices(styles.keys.toList(), styles.entries.firstOrNull { it.value == title.format }?.key,
            { it.orEmpty() }) { if (it != null) update(title.copy(format = styles.getValue(it))) }
        Interval(title.start, title.end, timeline.duration) { a, b -> update(title.copy(start = a, end = b)) }
        val rest = titles.filterNot { it.id == title.id }
        if (rest.any { it.start < title.end && it.end > title.start }) {
            Text("This title overlaps another title.", color = Rose)
        } else if (title.text.isNotBlank()) {
            Action("Apply", Icons.Rounded.Check, true) {
                close()
                editor.edit(at = title.start) { copy(titles = (rest + title).sortedBy { it.start }) }
            }
        }
        if (index >= 0) TextButton({
            close()
            editor.edit { copy(titles = titles.filterNot { it.id == title.id }) }
        }) { Text("Delete title") }
    }
}

@Composable
internal fun LayerPanel(editor: Editor, close: () -> Unit) {
    val timeline = editor.timeline
    val at = editor.frame
    val layers = timeline.adjustments
    fun fresh() = Adjustment(at, minOf(timeline.duration, at + 90))
    var saved by rememberSaveable {
        mutableStateOf(Json.encodeToString(layers.lastOrNull { at in it.start until it.end } ?: fresh()))
    }
    val layer = remember(saved) { Json.decodeFromString<Adjustment>(saved) }
    fun update(value: Adjustment) { saved = Json.encodeToString(value) }
    val index = layers.indexOfFirst { it.id == layer.id }
    Sheet("Adjustment layers", close) {
        if (layers.isNotEmpty()) {
            Choices(layers, layers.getOrNull(index), { "${it?.start} · ${Adjustment.names[it?.effect]}" }) {
                it?.let(::update)
            }
            if (layers.size < 64) Row {
                TextButton({ update(fresh()) }) { Text("New layer") }
                TextButton({ update(layer.copy(id = UUID.randomUUID().toString(), start = at,
                    end = minOf(at + layer.end - layer.start, timeline.duration))) }) { Text("Reuse at playhead") }
            }
        }
        Text("Layers apply in creation order, below titles and captions.", color = Soft)
        Choices(Adjustment.names.keys.toList(), layer.effect, Adjustment.names::getValue) {
            update(layer.copy(effect = it, amount = Adjustment.defaultAmount(it)))
        }
        Adjust("Amount", layer.amount, 0..100, "%") { update(layer.copy(amount = it)) }
        Interval(layer.start, layer.end, timeline.duration) { a, b -> update(layer.copy(start = a, end = b)) }
        if (index >= 0 || layers.size < 64) {
            Action("Apply", Icons.Rounded.Check, true) {
                close()
                editor.edit(at = layer.start) {
                    copy(adjustments = if (index == -1) layers + layer else layers.toMutableList().apply { set(index, layer) })
                }
            }
        } else Text("Remove a layer before adding another.", color = Rose)
        if (index >= 0) TextButton({
            close()
            editor.edit { copy(adjustments = layers.filterNot { it.id == layer.id }) }
        }) { Text("Delete layer") }
    }
}
