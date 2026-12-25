// SPDX-License-Identifier: GPL-3.0-or-later
package org.cutkind.editor

import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.media.MediaMetadataRetriever
import android.net.Uri
import androidx.annotation.OptIn
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.audio.SpeedProvider
import androidx.media3.common.util.UnstableApi
import androidx.media3.effect.BitmapOverlay
import androidx.media3.effect.RgbMatrix
import androidx.media3.transformer.EditedMediaItem
import java.io.File

// Clipping a cutaway or splitting a clip trims the output, not the original speed keys.
// Keep all contiguous source intervals in one Media3 item to avoid a decoder restart per key.
internal fun Span.motionGroups(): List<List<Motion>> {
    val timing = checkNotNull(clip).timing ?: return listOf(listOf(Motion(first, frames, start, start + frames)))
    val groups = mutableListOf<MutableList<Motion>>()
    for (part in timing.spans) {
        val a = maxOf(part.start, first)
        val b = minOf(part.end, first + frames)
        if (b <= a) continue
        val x = part.sourceAt(a)
        val input = if (part.count == 0) 0 else maxOf(1, part.sourceAt(b) - x)
        val previous = groups.lastOrNull()?.last()
        if (previous == null || previous.count == 0 || input == 0 || previous.source + previous.count != x) {
            groups.add(mutableListOf())
        }
        groups.last().add(Motion(x, input, start + a - first, start + b - first))
    }
    return groups
}

@OptIn(UnstableApi::class)
private class RampSpeed(parts: List<Motion>, sourceUs: Long) : SpeedProvider {
    private val boundaries = LongArray(parts.size) { us(parts[it].source) - us(parts.first().source) }
    private val rates = FloatArray(parts.size) {
        val p = parts[it]
        val duration = minOf(sourceUs, us(p.source + p.count)) - us(p.source)
        duration.toFloat() / (us(p.end) - us(p.start))
    }

    private fun index(timeUs: Long): Int {
        val i = boundaries.binarySearch(timeUs)
        return if (i >= 0) i else maxOf(0, -i - 2)
    }

    override fun getSpeed(timeUs: Long) = rates[index(timeUs)]
    override fun getNextSpeedChangeTimeUs(timeUs: Long) = boundaries.getOrNull(index(timeUs) + 1) ?: C.TIME_UNSET
}

// The derived PNG is never archived. ProjectStore.collect removes these alongside stale media.
private fun frozenPicture(source: File, frame: Int): File {
    val result = File(source.parentFile, "${source.name}.hold-$frame.png")
    if (result.isFile) return result
    val retriever = MediaMetadataRetriever()
    val bitmap = try {
        retriever.setDataSource(source.path)
        checkNotNull(retriever.getFrameAtTime(us(frame), MediaMetadataRetriever.OPTION_CLOSEST)) {
            "Could not read the freeze frame."
        }
    } finally { retriever.release() }
    val temp = File.createTempFile("hold", ".tmp", source.parentFile)
    try {
        temp.outputStream().use { check(bitmap.compress(Bitmap.CompressFormat.PNG, 100, it)) }
        check(temp.renameTo(result) || result.isFile)
        return result
    } finally {
        bitmap.recycle()
        temp.delete()
    }
}

@OptIn(UnstableApi::class)
internal fun Clip.mediaItem(media: File, parts: List<Motion>, audio: Boolean): EditedMediaItem.Builder {
    val first = parts.first()
    val last = parts.last()
    val file = File(media, source.file)
    val image = source.kind == Kind.IMAGE || first.count == 0
    val input = MediaItem.Builder().setUri(Uri.fromFile(if (first.count == 0) frozenPicture(file, first.source) else file))
    if (image) {
        input.setImageDurationMs((us(last.end - first.start) + 500) / 1000)
    } else {
        input.setClippingConfiguration(MediaItem.ClippingConfiguration.Builder()
            .setStartPositionUs(us(first.source))
            .setEndPositionUs(minOf(us(last.source + last.count), source.durationUs))
            .build())
    }
    return EditedMediaItem.Builder(input.build()).setRemoveAudio(!audio).setRemoveVideo(audio).also {
        if (!image) {
            it.setDurationUs(source.durationUs)
            if (timing != null) it.setSpeed(RampSpeed(parts, source.durationUs))
        }
    }
}

@OptIn(UnstableApi::class)
internal class TitleOverlay(private val titles: List<Title>, width: Int, height: Int) : BitmapOverlay() {
    private val bitmap by lazy { Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888) }
    private var current: Title? = null

    override fun getBitmap(presentationTimeUs: Long): Bitmap {
        val frame = ((presentationTimeUs * FPS + 500_000) / 1_000_000).toInt()
        val index = titles.binarySearch { if (frame < it.start) 1 else if (frame >= it.end) -1 else 0 }
        val title = titles.getOrNull(index)
        if (current != title) {
            bitmap.eraseColor(Color.TRANSPARENT)
            if (title != null) CaptionTrack(format = title.format).drawCaption(Canvas(bitmap), title.text)
            current = title
        }
        return bitmap
    }
}

// Column-major RGBA. Media3 combines adjacent RGB transforms in creation order.
@OptIn(UnstableApi::class)
internal class LayerMatrix(private val layer: Adjustment) : RgbMatrix {
    private val identity = FloatArray(16) { if (it % 5 == 0) 1f else 0f }
    private val adjusted = identity.copyOf().apply {
        val y = floatArrayOf(.2126f, .7152f, .0722f)
        val mix = layer.amount / 100f
        for (row in 0..2) for (col in 0..3) {
            val target = when (layer.effect) {
                "invert" -> if (col == 3) 1f else if (col == row) -1f else 0f
                "sepia" -> if (col == 3) floatArrayOf(18f, 6f, 0f)[row] / 255
                    else y[col] * floatArrayOf(1.15f, 1f, .78f)[row]
                else -> if (col == 3) 0f else y[col]
            }
            val i = col * 4 + row
            this[i] += (target - this[i]) * mix
        }
    }
    override fun getMatrix(presentationTimeUs: Long, useHdr: Boolean): FloatArray {
        val frame = ((presentationTimeUs * FPS + 500_000) / 1_000_000).toInt()
        return if (frame in layer.start until layer.end) adjusted else identity
    }
}
