// SPDX-License-Identifier: GPL-3.0-or-later
package org.cutkind.editor

import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Typeface
import android.text.Layout
import android.text.StaticLayout
import android.text.TextPaint
import androidx.annotation.OptIn
import androidx.media3.common.util.UnstableApi
import androidx.media3.effect.BitmapOverlay
import androidx.media3.effect.StaticOverlaySettings
import kotlin.math.ceil
import kotlin.math.roundToInt

// One transparent canvas per composition. Only redraw and upload when the active cue changes.
@OptIn(UnstableApi::class)
internal class CaptionOverlay(
    private val track: CaptionTrack, private val duration: Int, width: Int, height: Int
) : BitmapOverlay() {
    private val bitmap by lazy { Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888) }
    private var current: CaptionCue? = null
    private fun frame(timeUs: Long) = ((timeUs * FPS + 500_000) / 1_000_000).toInt()

    override fun getBitmap(presentationTimeUs: Long): Bitmap {
        val cue = track.cueAt(frame(presentationTimeUs))
        if (current != cue) {
            bitmap.eraseColor(Color.TRANSPARENT)
            if (cue != null) track.drawCaption(Canvas(bitmap), cue.text)
            current = cue
        }
        return bitmap
    }

    override fun getOverlaySettings(presentationTimeUs: Long): StaticOverlaySettings {
        val frame = frame(presentationTimeUs)
        val cue = track.cueAt(frame)
        val alpha = cue?.let { track.alpha(it, frame, duration) } ?: 1f
        return StaticOverlaySettings.Builder().setAlphaScale(alpha).build()
    }
}

internal fun CaptionTrack.drawCaption(canvas: Canvas, content: String,
                                      w: Int = canvas.width, h: Int = canvas.height) {
    val maxWidth = w * 8 / 10
    val base = minOf(w / (if (w < h) 19 else 34), h / 19)
    val face = when (format.font) {
        "Mono" -> Typeface.MONOSPACE
        "Serif" -> Typeface.SERIF
        else -> Typeface.DEFAULT
    }
    val ink = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
        color = Color.parseColor(text)
        typeface = Typeface.create(face, if (preset == "Punch") 700 else 600, false)
        textSize = (base * format.size / 100f).roundToInt().coerceAtLeast(1).toFloat()
    }
    var layout: StaticLayout
    while (true) {
        layout = StaticLayout.Builder.obtain(content, 0, content.length, ink, maxWidth)
            .setAlignment(Layout.Alignment.ALIGN_CENTER).setIncludePad(false).build()
        if (layout.height <= h * .72f || ink.textSize <= 1f) break
        ink.textSize = (ink.textSize * .9f).toInt().coerceAtLeast(1).toFloat()
    }
    val width = ceil((0 until layout.lineCount).maxOf { layout.getLineWidth(it) })
    val x = when (format.alignment) {
        "Left" -> w * .1f
        "Right" -> w * .9f - width
        else -> (w - width) / 2
    }
    val y = when (format.position) {
        "Top" -> h * .14f
        "Middle" -> (h - layout.height) / 2f
        else -> h * .86f - layout.height
    }
    if (format.background) {
        val bg = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = Color.parseColor(panel)
            if (preset == "Clean" && format.backgroundColor.isEmpty()) alpha = 218
        }
        val pad = ink.textSize / 4
        canvas.drawRoundRect(x - 2 * pad, y - pad, x + width + 2 * pad,
            y + layout.height + pad, pad, pad, bg)
    }
    canvas.save()
    canvas.translate(x + (width - maxWidth) / 2, y)
    layout.draw(canvas)
    canvas.restore()
}
