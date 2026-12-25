// SPDX-License-Identifier: GPL-3.0-or-later
package org.cutkind.editor

import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlin.math.roundToInt

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun Sheet(title: String, close: () -> Unit, body: @Composable ColumnScope.() -> Unit) {
    ModalBottomSheet(onDismissRequest = close, sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        containerColor = Panel) {
        Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(horizontal = 24.dp)
            .padding(bottom = 30.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(title, Modifier.weight(1f), fontWeight = FontWeight.Bold, fontSize = 22.sp)
                IconButton(close) { Icon(Icons.Rounded.Close, "Close") }
            }
            body()
        }
    }
}

@Composable
internal fun Adjust(name: String, value: Int, range: IntRange, suffix: String = "", time: Boolean = false,
                   change: (Int) -> Unit) {
    Column {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(name, modifier = Modifier.weight(1f))
            Text(if (time) timecode(value) else "$value$suffix", color = Rose)
        }
        Row(verticalAlignment = Alignment.CenterVertically) {
            IconButton({ change(value - 1) }, enabled = value > range.first) { Icon(Icons.Rounded.Remove, "Decrease $name") }
            if (range.first < range.last) Slider(value.toFloat(), { change(it.roundToInt()) },
                Modifier.weight(1f), valueRange = range.first.toFloat()..range.last.toFloat())
            else Spacer(Modifier.weight(1f))
            IconButton({ change(value + 1) }, enabled = value < range.last) { Icon(Icons.Rounded.Add, "Increase $name") }
        }
    }
}

@Composable
internal fun <T> Choices(options: List<T>, selected: T, label: (T) -> String, change: (T) -> Unit) {
    Row(Modifier.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        for (option in options) FilterChip(selected == option, { change(option) }, { Text(label(option)) })
    }
}

@Composable
fun Inspector(editor: Editor, original: Clip, panel: PanelType, close: () -> Unit) {
    var clip by remember(original) { mutableStateOf(original) }
    val project = editor.timeline
    val title = when (panel) {
        PanelType.TRIM -> "Trim"
        PanelType.MOVE -> "Move clip"
        PanelType.FRAME -> "Framing"
        else -> "Audio"
    }
    Sheet(title, close) {
        when (panel) {
            PanelType.TRIM -> {
                val lane = project.onTrack(clip.track)
                val previous = lane.lastOrNull { it.end <= original.start }?.end ?: 0
                val next = lane.firstOrNull { it.start >= original.end }?.start ?: LIMIT
                val earliest = maxOf(0, original.first + previous - original.start)
                val latest = minOf(clip.trimLimit, original.first + next - original.start)
                val end = clip.first + clip.frames
                Adjust("In", clip.first, earliest until end, time = true) { clip = original.trim(it, end) }
                Adjust("Out", end, clip.first + 1..latest, time = true) { clip = original.trim(clip.first, it) }
                Text("Duration  ${timecode(clip.frames)}  ·  ${clip.frames} frames", color = Soft)
            }
            PanelType.MOVE -> {
                val lane = project.onTrack(original.track)
                val index = lane.indexOf(original)
                if (lane.size > 1) Row {
                    if (index > 0) TextButton({ close(); editor.swap(original, -1) }) { Text("Swap with previous") }
                    if (index < lane.lastIndex) TextButton({ close(); editor.swap(original, 1) }) { Text("Swap with next") }
                }
                val tracks = project.tracks.filter { it.audio == clip.audioOnly }
                Choices(tracks, project.track(clip.track), project::label) { clip = clip.copy(track = it.id) }
                Adjust("Start", clip.start, 0..minOf(LIMIT - clip.frames, project.duration + 30 * FPS), time = true) {
                    clip = clip.copy(start = it)
                }
                TextButton({ clip = clip.copy(start = minOf(editor.frame, LIMIT - clip.frames)) }) {
                    Text("Start at playhead")
                }
            }
            PanelType.FRAME -> {
                Choices(listOf(false, true), clip.fill, { if (it) "Fill" else "Fit" }) {
                    clip = clip.copy(fill = it, zoom = 100, x = 0, y = 0)
                }
                Adjust("Zoom", clip.zoom, 25..400, "%") { clip = clip.copy(zoom = it) }
                Adjust("Horizontal", clip.x, -200..200, "%") { clip = clip.copy(x = it) }
                Adjust("Vertical", clip.y, -200..200, "%") { clip = clip.copy(y = it) }
            }
            PanelType.AUDIO -> {
                val sound = clip.sound
                fun setSound(value: Sound) { clip = clip.copy(sound = value) }
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text("Mute", Modifier.weight(1f))
                    Switch(sound.muted, { setSound(sound.copy(muted = it)) })
                }
                Adjust("Volume", sound.volume, 0..Sound.MAX_VOLUME, "%") { setSound(sound.copy(volume = it)) }
                Adjust("Fade in", sound.fadeIn, 0..clip.frames, time = true) { setSound(sound.copy(fadeIn = it)) }
                Adjust("Fade out", sound.fadeOut, 0..clip.frames, time = true) { setSound(sound.copy(fadeOut = it)) }
                Choices(listOf("none", "echo", "slapback", "room", "tremolo"), sound.effect,
                    { it.replaceFirstChar(Char::uppercase) }) {
                    setSound(sound.copy(effect = it, amount = if (it == "echo") 35 else 50))
                }
                if (sound.effect != "none") Adjust("Amount", sound.amount, 1..if (sound.effect == "echo") 90 else 100) {
                    setSound(sound.copy(amount = it))
                }
            }
            else -> Unit
        }
        val problem = runCatching { project.replace(clip) }.exceptionOrNull()
        if (problem == null) Action("Apply", Icons.Rounded.Check, true) { close(); editor.apply(clip) }
        else Text(problem.message.orEmpty(), color = Rose)
    }
}

@Composable
fun ExportPanel(timeline: Timeline, close: () -> Unit, start: (Int, Boolean) -> Unit) {
    val sizes by produceState<List<Int>?>(null, timeline) {
        value = withContext(Dispatchers.IO) { Movie.resolutions(timeline) }
    }
    Sheet("Export MP4", close) {
        if (android.os.Build.VERSION.SDK_INT >= 33) {
            val context = androidx.compose.ui.platform.LocalContext.current
            val permission = android.Manifest.permission.POST_NOTIFICATIONS
            var granted by remember {
                mutableStateOf(context.checkSelfPermission(permission) == android.content.pm.PackageManager.PERMISSION_GRANTED)
            }
            val request = androidx.activity.compose.rememberLauncherForActivityResult(
                androidx.activity.result.contract.ActivityResultContracts.RequestPermission()
            ) { granted = it }
            if (!granted) TextButton({ request.launch(permission) }) {
                Text("Show export progress in notifications")
            }
        }
        val options = sizes
        when {
            options == null -> CircularProgressIndicator()
            options.isEmpty() -> Text("No compatible MP4 encoder was found on this device.")
            else -> {
                var edge by remember { mutableIntStateOf(if (1080 in options) 1080 else options.last()) }
                Choices(options, edge, { "${it}p" }) { edge = it }
                val long = edge * 16 / 9
                val size = if (timeline.vertical) "$edge × $long" else "$long × $edge"
                Text("$size  ·  H.264  ·  ${timecode(timeline.duration)}", color = Soft)
                Action("Save to Photos", Icons.Rounded.PhotoLibrary, true) { start(edge, true) }
                Action("Save to Files", Icons.Rounded.FolderOpen) { start(edge, false) }
            }
        }
    }
}
