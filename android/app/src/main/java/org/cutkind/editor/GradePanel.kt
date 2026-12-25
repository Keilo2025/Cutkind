// SPDX-License-Identifier: GPL-3.0-or-later
package org.cutkind.editor

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.RectF
import android.media.MediaMetadataRetriever
import android.provider.OpenableColumns
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.*
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.layout.*
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import java.io.File
import kotlin.math.*
import kotlinx.coroutines.*

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun GradePanel(editor: Editor, clip: Clip, close: () -> Unit) {
    var g by remember(clip) { mutableStateOf(clip.grade ?: Grade()) }
    val scope = rememberCoroutineScope()
    val resolver = LocalContext.current.contentResolver
    var issue by remember { mutableStateOf<String?>(null) }
    var importing by remember { mutableStateOf(false) }
    val picker = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
        if (uri != null) scope.launch {
            importing = true
            issue = null
            try {
                val lut = withContext(Dispatchers.IO) {
                    val name = resolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)
                        ?.use { if (it.moveToFirst()) it.getString(0) else null } ?: "Look.cube"
                    checkNotNull(resolver.openInputStream(uri)).use { ColorCube.parse(it, name) }
                }
                g = g.copy(lut = lut)
            } catch (e: Exception) { issue = e.message ?: "Couldn’t import LUT." }
            finally { importing = false }
        }
    }
    val vertical = editor.timeline.vertical
    val offset = (editor.frame - clip.start).coerceIn(0, clip.frames - 1)
    val original by produceState<Bitmap?>(null, clip, vertical, offset) {
        value = withContext(Dispatchers.IO) {
            runCatching { sampleFrame(File(editor.store.media, clip.source.file), clip, vertical, offset) }.getOrNull()
        }
        if (value == null) issue = "Frame unavailable."
    }
    var wave by remember { mutableStateOf(false) }
    val sample by produceState<Pair<Bitmap, Bitmap>?>(null, original, g, wave) {
        val frame = original ?: return@produceState
        delay(30)
        value = withContext(Dispatchers.Default) { gradeSample(frame, g, wave) }
    }
    ModalBottomSheet(onDismissRequest = close, sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        containerColor = Panel) {
        Column(Modifier.fillMaxWidth().padding(horizontal = 18.dp).padding(bottom = 12.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                IconButton(close) { Icon(Icons.Rounded.Close, "Cancel") }
                Text("Color correction & grading", Modifier.weight(1f))
                TextButton({
                    close()
                    editor.apply(clip.copy(grade = g.takeUnless { it == Grade() }))
                }, enabled = !importing) { Text("Apply") }
            }
            sample?.let { (image, plot) ->
                Row(Modifier.fillMaxWidth().height(126.dp), verticalAlignment = Alignment.CenterVertically) {
                    Image(image.asImageBitmap(), "Selected clip", Modifier.weight(1f).fillMaxHeight())
                    Column(Modifier.weight(1.3f), horizontalAlignment = Alignment.CenterHorizontally) {
                        TextButton({ wave = !wave }) {
                            Text(if (wave) "Luma waveform" else "RGB histogram")
                            Icon(Icons.Rounded.SwapHoriz, "Switch scope")
                        }
                        Image(plot.asImageBitmap(), "Scope", Modifier.fillMaxWidth().weight(1f))
                    }
                }
            }
            issue?.let { Text(it, color = Rose) }
            Column(Modifier.weight(1f, fill = false).verticalScroll(rememberScrollState()),
                verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceEvenly) {
                    GradeWheel(g, false) { g = it }
                    GradeWheel(g, true) { g = it }
                }
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text("Exposure")
                    Slider(g.ev.toFloat(), { g = g.copy(ev = it.roundToInt()) }, Modifier.weight(1f),
                        valueRange = -30f..30f, steps = 59)
                    Text("${g.ev / 10f} EV", color = Rose)
                }
                Adjust("Temperature", g.temperature, -100..100) { g = g.copy(temperature = it) }
                Adjust("Tint", g.tint, -100..100) { g = g.copy(tint = it) }
                Row(verticalAlignment = Alignment.CenterVertically) {
                    TextButton({ picker.launch(arrayOf("*/*")) }, enabled = !importing) { Text("Import LUT") }
                    if (importing) CircularProgressIndicator(Modifier.size(24.dp))
                    g.lut?.let {
                        Text(it.name, Modifier.weight(1f), maxLines = 1)
                        IconButton({ g = g.copy(lut = null, intensity = 100) }) { Icon(Icons.Rounded.Close, "Remove LUT") }
                    }
                }
                if (g.lut != null) Adjust("LUT mix", g.intensity, 0..100, "%") { g = g.copy(intensity = it) }
                Text("Tonal range")
                Choices((0..3).toList(), g.target, { listOf("All", "Shadows", "Midtones", "Highlights")[it] }) {
                    g = g.copy(target = it)
                }
                Text("Mask")
                Choices((0..2).toList(), g.mask, { listOf("None", "Ellipse", "Rectangle")[it] }) {
                    g = g.copy(mask = it)
                }
                if (g.mask != 0) {
                    Adjust("Center X", g.centerX, 0..100, "%") { g = g.copy(centerX = it) }
                    Adjust("Center Y", g.centerY, 0..100, "%") { g = g.copy(centerY = it) }
                    Adjust("Width", g.width, 1..100, "%") { g = g.copy(width = it) }
                    Adjust("Height", g.height, 1..100, "%") { g = g.copy(height = it) }
                    Adjust("Feather", g.feather, 0..100, "%") { g = g.copy(feather = it) }
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Text("Invert mask", Modifier.weight(1f))
                        Switch(g.invert, { g = g.copy(invert = it) })
                    }
                }
                TextButton({ g = Grade(); issue = null }) { Text("Reset color") }
            }
        }
    }
}

@Composable
private fun GradeWheel(g: Grade, balance: Boolean, update: (Grade) -> Unit) {
    val current by rememberUpdatedState(g)
    Column(horizontalAlignment = Alignment.CenterHorizontally) {
        Canvas(Modifier.size(110.dp).pointerInput(balance) {
            awaitEachGesture {
                var touch = awaitFirstDown()
                do {
                    val p = touch.position - Offset(size.width / 2f, size.height / 2f)
                    val r = size.width * .42f
                    if (balance) {
                        fun value(x: Float) = (x * 100 / r).roundToInt().coerceIn(-100, 100)
                        update(current.copy(temperature = value(p.x), tint = value(-p.y)))
                    } else if (p.getDistance() > r / 5) {
                        update(current.copy(ev = (atan2(p.x, -p.y) * 40 / PI).roundToInt().coerceIn(-30, 30)))
                    }
                    touch.consume()
                    touch = awaitPointerEvent().changes.firstOrNull { it.id == touch.id } ?: break
                } while (touch.pressed)
            }
        }) {
            val r = size.width * .42f
            val colors = if (balance) listOf(Color(0xffffb35f), Color.Green, Color.Blue, Color.Magenta, Color(0xffffb35f))
                else listOf(Color.White, Color.Gray, Color.Black, Color.Gray, Color.White)
            drawCircle(Brush.sweepGradient(colors), radius = r, style = Stroke(12.dp.toPx()))
            val a = ((g.ev / 40f - .5f) * PI).toFloat()
            val p = center + (if (balance) Offset(g.temperature / 100f, -g.tint / 100f) else Offset(cos(a), sin(a))) * r
            drawCircle(Color.White, 7.dp.toPx(), p)
            drawCircle(Panel, 5.dp.toPx(), p)
        }
        Text(if (balance) "White balance" else "Exposure (EV)", color = Soft, style = MaterialTheme.typography.labelMedium)
    }
}

private fun sampleFrame(file: File, clip: Clip, vertical: Boolean, offset: Int): Bitmap {
    val w = if (vertical) 216 else 384
    val h = if (vertical) 384 else 216
    val source = if (clip.source.kind == Kind.IMAGE) {
        val options = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeFile(file.path, options)
        options.inJustDecodeBounds = false
        while (maxOf(options.outWidth, options.outHeight) / options.inSampleSize.coerceAtLeast(1) > 1536)
            options.inSampleSize = options.inSampleSize.coerceAtLeast(1) * 2
        BitmapFactory.decodeFile(file.path, options)
    } else {
        val reader = MediaMetadataRetriever()
        try {
            reader.setDataSource(file.path)
            val index = clip.first + offset
            reader.getScaledFrameAtTime(us(clip.timing?.sourceAt(index) ?: index),
                MediaMetadataRetriever.OPTION_CLOSEST, 1536, 1536)
        } finally { reader.release() }
    }
    checkNotNull(source)
    val sx = w.toFloat() / source.width
    val sy = h.toFloat() / source.height
    val scale = (if (clip.fill) maxOf(sx, sy) else minOf(sx, sy)) * clip.zoom / 100
    val dx = source.width * scale / 2
    val dy = source.height * scale / 2
    val x = w * (.5f + clip.x / 100f)
    val y = h * (.5f + clip.y / 100f)
    val output = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888)
    output.eraseColor(android.graphics.Color.BLACK)
    android.graphics.Canvas(output).drawBitmap(source, null, RectF(x-dx, y-dy, x+dx, y+dy), null)
    source.recycle()
    return output
}

internal fun gradeSample(frame: Bitmap, grade: Grade, waveform: Boolean): Pair<Bitmap, Bitmap> {
    val w = frame.width
    val h = frame.height
    val pixels = IntArray(w*h)
    frame.getPixels(pixels, 0, w, 0, 0, w, h)
    grade.apply(pixels, w, h)
    val plot = IntArray(256 * 100) { 0xff100e16.toInt() }
    val bins = IntArray(768)
    for ((i, p) in pixels.withIndex()) {
        val r = p ushr 16 and 255
        val g = p ushr 8 and 255
        val b = p and 255
        if (waveform) {
            val y = 99 - ((.2126*r + .7152*g + .0722*b) * 99/255).roundToInt()
            plot[y * 256 + (i % w) * 256 / w] = 0xff82e6d4.toInt()
        } else {
            bins[r]++
            bins[256+g]++
            bins[512+b]++
        }
    }
    if (!waveform) {
        val peak = ln1p(bins.max().toDouble())
        for ((i, n) in bins.withIndex()) {
            val bar = ceil(ln1p(n.toDouble()) * 100 / peak).toInt().coerceAtMost(100)
            for (y in 0 until bar) {
                val j = (99-y)*256 + i%256
                plot[j] = plot[j] or (240 shl (16-8*(i/256)))
            }
        }
    }
    return Bitmap.createBitmap(pixels, w, h, Bitmap.Config.ARGB_8888) to
        Bitmap.createBitmap(plot, 256, 100, Bitmap.Config.ARGB_8888)
}
