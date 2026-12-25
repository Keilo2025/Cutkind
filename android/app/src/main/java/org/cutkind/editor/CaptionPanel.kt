// SPDX-License-Identifier: GPL-3.0-or-later
package org.cutkind.editor

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.nativeCanvas
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json

@Composable
internal fun CaptionPanel(timeline: Timeline, frame: Int, dismiss: () -> Unit, save: (CaptionTrack, Int) -> Unit) {
    val initial = timeline.captions
    val playhead = rememberSaveable { frame.coerceIn(0, (timeline.duration - 1).coerceAtLeast(0)) }
    val existing = initial.cueAt(playhead)
    val cue = remember { existing ?: initial.newCue(playhead, timeline.duration) } ?: return
    var text by rememberSaveable { mutableStateOf(cue.text) }
    var corrections by rememberSaveable { mutableStateOf(emptyMap<String, String>()) }
    var focusedLine by remember { mutableStateOf<CaptionCue?>(null) }
    val sample = focusedLine?.let { corrections[it.id] ?: it.text } ?: text
    var start by rememberSaveable { mutableStateOf(cue.start.toString()) }
    var end by rememberSaveable { mutableStateOf(cue.end.toString()) }
    var visible by rememberSaveable { mutableStateOf(initial.visible) }
    var preset by rememberSaveable { mutableStateOf(initial.preset) }
    var animation by rememberSaveable { mutableStateOf(initial.animation) }
    var settings by rememberSaveable { mutableStateOf(Json.encodeToString(initial.format)) }
    val format = remember(settings) { Json.decodeFromString<CaptionFormat>(settings) }
    fun update(value: CaptionFormat) { settings = Json.encodeToString(value) }
    val track = initial.copy(visible = visible, preset = preset, format = format, animation = animation)
    val lines = remember(initial, cue.id) { initial.cues.filterNot { it.id == cue.id } }
    fun revisedLines() = lines.map { line ->
        corrections[line.id]?.let { line.copy(text = it) } ?: line
    }
    fun validText(value: String) = value.isNotBlank() && value.length <= 500 && '\u0000' !in value
    val validLines = corrections.values.all(::validText)
    val a = start.toIntOrNull() ?: -1
    val b = end.toIntOrNull() ?: -1
    val formatOnly = existing == null && text.isEmpty() && lines.isNotEmpty()
    val problem = when {
        !format.valid() -> "Use six digits for each hex color."
        formatOnly -> null
        !validText(text) -> "Enter 1 to 500 characters."
        a < 0 || b <= a || b > maxOf(timeline.duration, cue.end) -> "Choose a start and a later end within the video."
        lines.any { it.start < b && it.end > a } -> "This caption overlaps another caption."
        else -> null
    }

    AlertDialog(
        onDismissRequest = dismiss,
        title = { Text("Captions") },
        text = {
            Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                OutlinedTextField(text, { text = it }, Modifier.fillMaxWidth(), maxLines = 4,
                    label = { Text(if (existing == null) "Add at playhead" else "Edit caption") })
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    val keyboard = KeyboardOptions(keyboardType = KeyboardType.Number)
                    OutlinedTextField(start, { start = it }, Modifier.weight(1f), singleLine = true,
                        label = { Text("Start") }, keyboardOptions = keyboard)
                    OutlinedTextField(end, { end = it }, Modifier.weight(1f), singleLine = true,
                        label = { Text("End") }, keyboardOptions = keyboard)
                }
                Text("Frames at 30 fps. The end frame is excluded.", style = MaterialTheme.typography.bodySmall)
                if (problem != null && (text.isNotEmpty() || existing != null || !format.valid())) {
                    Text(problem, color = MaterialTheme.colorScheme.error)
                }
                if (existing != null) {
                    TextButton(onClick = { save(initial.copy(cues = revisedLines()), cue.start) }, enabled = validLines) {
                        Text("Delete caption", color = MaterialTheme.colorScheme.error)
                    }
                }
                if (lines.isNotEmpty()) {
                    Text("Other captions", style = MaterialTheme.typography.titleMedium)
                    LazyColumn(Modifier.fillMaxWidth().heightIn(max = 200.dp)) {
                        items(lines, key = { it.id }) { line ->
                            val value = corrections[line.id] ?: line.text
                            OutlinedTextField(value, { corrections = corrections + (line.id to it) },
                                modifier = Modifier.fillMaxWidth().onFocusChanged {
                                    if (it.isFocused) focusedLine = line
                                    else if (focusedLine?.id == line.id) focusedLine = null
                                },
                                label = { Text(timecode(line.start)) }, maxLines = 4,
                                isError = !validText(value))
                            if (!validText(value)) {
                                Text("Enter 1 to 500 characters.", color = MaterialTheme.colorScheme.error)
                            }
                        }
                    }
                }
                HorizontalDivider()
                Text("All captions", style = MaterialTheme.typography.titleMedium)
                if (format.valid()) {
                    Canvas(Modifier.align(Alignment.CenterHorizontally).heightIn(max = 132.dp)
                        .aspectRatio(if (timeline.vertical) 9f / 16f else 16f / 9f)
                        .background(Color(0xff594875))) {
                        track.drawCaption(drawContext.canvas.nativeCanvas, sample.take(500).ifBlank { "Caption preview" },
                            size.width.toInt(), size.height.toInt())
                    }
                }
                CaptionToggle("Show on video", visible) { visible = it }
                Choices("Preset", listOf("Clean", "Punch"), preset) { preset = it }
                Choices("Animation", CaptionTrack.animations, animation) { animation = it }
                Choices("Font", CaptionFormat.fonts, format.font) { update(format.copy(font = it)) }
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text("Size", Modifier.weight(1f))
                    TextButton({ update(format.copy(size = format.size - 10)) }, enabled = format.size > 50,
                        modifier = Modifier.semantics { contentDescription = "Decrease size" }) { Text("−") }
                    Text("%s%%".format(format.size))
                    TextButton({ update(format.copy(size = format.size + 10)) }, enabled = format.size < 200,
                        modifier = Modifier.semantics { contentDescription = "Increase size" }) { Text("+") }
                }
                CaptionColor("Text color", format.textColor, track.text) { update(format.copy(textColor = it)) }
                CaptionToggle("Background", format.background) { update(format.copy(background = it)) }
                if (format.background) {
                    CaptionColor("Background color", format.backgroundColor, track.panel) {
                        update(format.copy(backgroundColor = it))
                    }
                }
                Choices("Position", CaptionFormat.positions, format.position) { update(format.copy(position = it)) }
                Choices("Horizontal position", CaptionFormat.alignments, format.alignment) {
                    update(format.copy(alignment = it))
                }
                TextButton({ update(CaptionFormat()) }) { Text("Reset formatting") }
            }
        },
        confirmButton = {
            Button(onClick = {
                if (formatOnly) save(track.copy(cues = revisedLines()), playhead)
                else {
                    val revised = cue.copy(start = a, frames = b - a, text = text)
                    save(track.copy(cues = (revisedLines() + revised).sortedBy { it.start }), a)
                }
            }, enabled = problem == null && validLines) { Text("Apply") }
        },
        dismissButton = { TextButton(onClick = dismiss) { Text("Cancel") } }
    )
}

@Composable
internal fun Choices(label: String, options: List<String>, value: String, change: (String) -> Unit) {
    Column {
        Text(label)
        FlowRow(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            options.forEach { item ->
                FilterChip(item == value, { change(item) }, { Text(item) })
            }
        }
    }
}

@Composable
internal fun CaptionToggle(label: String, checked: Boolean, change: (Boolean) -> Unit) {
    Row(verticalAlignment = Alignment.CenterVertically) {
        Text(label, Modifier.weight(1f))
        Switch(checked, change, Modifier.semantics { contentDescription = label })
    }
}

@Composable
private fun CaptionColor(label: String, value: String, resolved: String, change: (String) -> Unit) {
    Column {
        OutlinedTextField(value.removePrefix("#"), {
            val digits = it.removePrefix("#").filter { c -> c in "0123456789abcdefABCDEF" }.take(6)
            change(if (digits.isEmpty()) "" else "#$digits")
        }, label = { Text(label) }, singleLine = true, prefix = { Text("#") },
            placeholder = { Text(resolved.removePrefix("#")) }, modifier = Modifier.fillMaxWidth())
        FlowRow(Modifier.fillMaxWidth()) {
            for ((name, hex) in listOf("White" to "#ffffff", "Black" to "#000000", "Yellow" to "#ffdc40",
                "Rose" to "#f0b4ca", "Mint" to "#80cfb3", "Blue" to "#69baff", "Red" to "#ff364a")) {
                Box(Modifier.size(48.dp).clickable(role = Role.Button) { change(hex) }
                    .semantics { contentDescription = "$label $name" }.padding(9.dp)
                    .border(if (resolved.equals(hex, true)) 3.dp else 1.dp, MaterialTheme.colorScheme.onSurface, CircleShape)
                    .padding(4.dp).background(Color(android.graphics.Color.parseColor(hex)), CircleShape))
            }
        }
    }
}
