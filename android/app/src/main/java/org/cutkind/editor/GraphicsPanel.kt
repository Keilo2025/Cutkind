// SPDX-License-Identifier: GPL-3.0-or-later
package org.cutkind.editor

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.Saver
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.nativeCanvas
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import kotlin.math.roundToInt

@Composable
internal fun SafeGuides(modifier: Modifier) {
    Canvas(modifier) {
        for (inset in listOf(.05f, .1f)) {
            drawRect(if (inset == .05f) Color.White.copy(alpha = .75f) else Rose,
                topLeft = Offset(size.width * inset, size.height * inset),
                size = size * (1f - 2 * inset), style = Stroke(width = 1.dp.toPx()))
        }
    }
}

@Composable
internal fun GraphicsPanel(timeline: Timeline, frame: Int, guides: Boolean, showGuides: (Boolean) -> Unit,
                           close: () -> Unit, save: (List<Graphic>, Int) -> Unit) {
    if (timeline.duration <= 0) return
    val position = rememberSaveable { frame.coerceIn(0, timeline.duration - 1) }
    val original = timeline.graphics.graphicAt(position)
    val others = timeline.graphics.filterNot { it.start == original?.start }
    val next = others.firstOrNull { it.start > position }?.start ?: timeline.duration
    val initial = original ?: Graphic(position, minOf(90, minOf(next, timeline.duration) - position))
    val duration = maxOf(timeline.duration, initial.end)
    var item by rememberSaveable(stateSaver = Saver<Graphic, String>(
        save = { Json.encodeToString(it) }, restore = { Json.decodeFromString<Graphic>(it) }
    )) { mutableStateOf(initial) }
    fun update(new: Graphic) { item = new }
    var start by rememberSaveable { mutableStateOf(initial.start.toString()) }
    var length by rememberSaveable { mutableStateOf(initial.frames.toString()) }
    var local by rememberSaveable { mutableIntStateOf(position - initial.start) }
    val a = start.toIntOrNull() ?: -1
    val count = length.toIntOrNull() ?: -1
    val issue = when {
        item.text.isBlank() -> "Enter a name or title."
        a !in 0 until duration || count !in 1..duration - a -> "Keep the graphic inside the video."
        count <= item.keys.last().frame -> "Length must include the last key."
        others.any { it.start < a + count && it.end > a } -> "Graphics can’t overlap."
        else -> null
    }
    val pose = item.at(local)
    val keyed = item.keys.any { it.frame == local }
    fun key(value: GraphicKey) = update(item.put(value))
    AlertDialog(onDismissRequest = close, title = { Text("Motion graphics") }, text = {
        BoxWithConstraints {
            val portrait = timeline.vertical
            val previewHeight = minOf(145.dp, maxHeight * .28f)
            Column {
                Box(Modifier.align(Alignment.CenterHorizontally).heightIn(max = previewHeight)
                    .aspectRatio(if (portrait) 9f / 16 else 16f / 9).background(Color(0xff594875))) {
                    Canvas(Modifier.fillMaxSize()) {
                        item.copy(text = item.text.ifBlank { item.style }).draw(drawContext.canvas.nativeCanvas,
                            pose, size.width, size.height)
                    }
                    if (guides) SafeGuides(Modifier.fillMaxSize())
                }
                Column(Modifier.weight(1f, fill = false).verticalScroll(rememberScrollState()),
                    verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Choices("Style", listOf("Lower third", "Title"), item.style) { update(item.copy(style = it)) }
                    OutlinedTextField(item.text, { if (it.length <= 100) update(item.copy(text = it)) },
                        label = { Text("Name or title") }, singleLine = true, modifier = Modifier.fillMaxWidth())
                    OutlinedTextField(item.detail, { if (it.length <= 100) update(item.copy(detail = it)) },
                        label = { Text("Second line (optional)") }, singleLine = true, modifier = Modifier.fillMaxWidth())
                    Choices("Font", CaptionFormat.fonts, item.font) { update(item.copy(font = it)) }
                    val colors = mapOf("Rose" to "#f0b4ca", "Mint" to "#80cfb3", "Blue" to "#69baff",
                        "Yellow" to "#ffdc40", "White" to "#ffffff")
                    Choices("Accent", colors.keys.toList(), colors.entries.firstOrNull { it.value == item.color }?.key.orEmpty()) {
                        update(item.copy(color = colors.getValue(it)))
                    }
                    CaptionToggle("Safe margins", guides, showGuides)
                    Text("Preview only · 5% action, 10% title", style = MaterialTheme.typography.bodySmall)
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        val keyboard = KeyboardOptions(keyboardType = KeyboardType.Number)
                        OutlinedTextField(start, { start = it }, Modifier.weight(1f), singleLine = true,
                            label = { Text("Start") }, keyboardOptions = keyboard)
                        OutlinedTextField(length, {
                            length = it
                            val n = it.toIntOrNull() ?: 0
                            if (n in (item.keys.last().frame + 1)..duration) {
                                local = minOf(local, n - 1)
                                update(item.copy(frames = n))
                            }
                        }, Modifier.weight(1f), singleLine = true, label = { Text("Length") }, keyboardOptions = keyboard)
                    }
                    Text("Frames at 30 fps", style = MaterialTheme.typography.bodySmall)
                    if (issue != null) Text(issue, color = MaterialTheme.colorScheme.error)
                    HorizontalDivider()
                    Text("Motion · " + item.keys.size + " keys", style = MaterialTheme.typography.titleMedium)
                    Text("Changing a value sets a key at this frame.", style = MaterialTheme.typography.bodySmall)
                    ValueControl("Frame", local, 0..item.frames - 1) { local = it }
                    FlowRow {
                        val previous = item.keys.lastOrNull { it.frame < local }
                        val nextKey = item.keys.firstOrNull { it.frame > local }
                        TextButton({ previous?.let { local = it.frame } }, enabled = previous != null) { Text("Previous") }
                        TextButton({
                            if (keyed) update(item.copy(keys = item.keys.filterNot { it.frame == local }))
                            else key(pose)
                        }, enabled = if (keyed) item.keys.size > 1 else item.keys.size < 5000) {
                            Text(if (keyed) "Remove key" else "Add key")
                        }
                        TextButton({ nextKey?.let { local = it.frame } }, enabled = nextKey != null) { Text("Next") }
                    }
                    ValueControl("X (%)", pose.x, -100..100) { key(pose.copy(x = it)) }
                    ValueControl("Y (%)", pose.y, -100..100) { key(pose.copy(y = it)) }
                    ValueControl("Scale (%)", pose.scale, 25..400) { key(pose.copy(scale = it)) }
                    ValueControl("Rotation (°)", pose.rotation, -360..360) { key(pose.copy(rotation = it)) }
                    ValueControl("Opacity (%)", pose.opacity) { key(pose.copy(opacity = it)) }
                    Choices("Mask", listOf("None", "Rectangle", "Ellipse"), item.mask) { update(item.copy(mask = it)) }
                    if (item.mask != "None") {
                        ValueControl("Width (%)", pose.width) { key(pose.copy(width = it)) }
                        ValueControl("Height (%)", pose.height) { key(pose.copy(height = it)) }
                    }
                    if (original != null) {
                        TextButton({ save(others, original.start) }) {
                            Text("Delete graphic", color = MaterialTheme.colorScheme.error)
                        }
                    }
                }
            }
        }
    }, confirmButton = {
        Button({
            save((others + item.copy(start = a, frames = count)).sortedBy { it.start }, a + local)
        }, enabled = issue == null) { Text("Apply") }
    }, dismissButton = { TextButton(close) { Text("Cancel") } })
}

@Composable
private fun ValueControl(label: String, value: Int, range: IntRange = 0..100, change: (Int) -> Unit) {
    Row(verticalAlignment = Alignment.CenterVertically) {
        Text(label, Modifier.weight(1f))
        TextButton({ change(value - 1) }, enabled = value > range.first,
            modifier = Modifier.semantics { contentDescription = "Decrease " + label }) { Text("−") }
        Text(value.toString())
        TextButton({ change(value + 1) }, enabled = value < range.last,
            modifier = Modifier.semantics { contentDescription = "Increase " + label }) { Text("+") }
    }
    if (range.first != range.last) {
        Slider(value.toFloat(), { change(it.roundToInt()) }, valueRange = range.first.toFloat()..range.last.toFloat(),
            modifier = Modifier.semantics { contentDescription = label })
    }
}
