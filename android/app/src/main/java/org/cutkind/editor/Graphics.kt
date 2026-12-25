// SPDX-License-Identifier: GPL-3.0-or-later
package org.cutkind.editor

import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Path
import android.graphics.Typeface
import androidx.annotation.OptIn
import androidx.media3.common.util.UnstableApi
import androidx.media3.effect.BitmapOverlay
import kotlinx.serialization.Serializable
import kotlin.math.roundToInt

@Serializable
data class GraphicKey(
    val frame: Int = 0, val x: Int = 0, val y: Int = 0, val scale: Int = 100,
    val rotation: Int = 0, val opacity: Int = 100, val width: Int = 100, val height: Int = 100
) {
    fun valid() = x in -100..100 && y in -100..100 && scale in 25..400 && rotation in -360..360 &&
        opacity in 0..100 && width in 0..100 && height in 0..100
}

@Serializable
data class Graphic(
    val start: Int, val frames: Int, val style: String = "Lower third",
    val font: String = "System", val text: String = "", val detail: String = "",
    val color: String = "#f0b4ca", val mask: String = "None", val keys: List<GraphicKey> = listOf(GraphicKey())
) {
    val end get() = start + frames

    fun at(local: Int): GraphicKey {
        val found = keys.binarySearchBy(local) { it.frame }
        if (found >= 0) return keys[found]
        val i = -found - 1
        if (i == 0) return keys.first().copy(frame = local)
        val a = keys[i - 1]
        val b = keys.getOrNull(i) ?: return a.copy(frame = local)
        fun mix(left: Int, right: Int) = (left + (right - left).toDouble() * (local - a.frame) /
            (b.frame - a.frame)).roundToInt()
        return GraphicKey(local, mix(a.x, b.x), mix(a.y, b.y), mix(a.scale, b.scale),
            mix(a.rotation, b.rotation), mix(a.opacity, b.opacity), mix(a.width, b.width), mix(a.height, b.height))
    }

    fun put(key: GraphicKey): Graphic {
        val rest = keys.filterNot { it.frame == key.frame }
        return if (rest.size >= 5000) this else copy(keys = (rest + key).sortedBy { it.frame })
    }
}

fun List<Graphic>.graphicAt(frame: Int): Graphic? =
    getOrNull(binarySearch { if (frame < it.start) 1 else if (frame >= it.end) -1 else 0 })

fun List<Graphic>.validateGraphics() {
    var end = 0
    for (item in this) {
        require(item.start in end until LIMIT && item.frames in 1..LIMIT - item.start &&
            item.style in listOf("Title", "Lower third") && item.mask in listOf("None", "Rectangle", "Ellipse") &&
            item.font in CaptionFormat.fonts && CaptionFormat.hex.matches(item.color) &&
            item.text.isNotBlank() && listOf(item.text, item.detail).all { value ->
                value.length <= 100 && value.none { it == '\u0000' || it == '\n' || it == '\r' }
            }) { "Check graphic text, color and timing. Graphics can’t overlap." }
        require(item.keys.size in 1..5000)
        var previous = -1
        for (key in item.keys) {
            require(key.valid() && key.frame in (previous + 1) until item.frames) { "Check graphic keyframes." }
            previous = key.frame
        }
        end = item.end
    }
}

@OptIn(UnstableApi::class)
internal class GraphicOverlay(private val graphics: List<Graphic>, width: Int, height: Int) : BitmapOverlay() {
    private val bitmap = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
    private val canvas = Canvas(bitmap)
    private var current: Graphic? = null
    private var pose: GraphicKey? = null

    override fun getBitmap(presentationTimeUs: Long): Bitmap {
        val frame = ((presentationTimeUs * FPS + 500_000) / 1_000_000).toInt()
        val graphic = graphics.graphicAt(frame)
        val key = graphic?.at(frame - graphic.start)?.copy(frame = 0)
        if (graphic !== current || key != pose) {
            bitmap.eraseColor(Color.TRANSPARENT)
            if (graphic != null && key != null) graphic.draw(canvas, key, bitmap.width.toFloat(), bitmap.height.toFloat())
            current = graphic
            pose = key
        }
        return bitmap
    }
}

internal fun Graphic.draw(canvas: Canvas, key: GraphicKey, w: Float, h: Float) {
    if (key.opacity == 0 || mask != "None" && (key.width == 0 || key.height == 0)) return
    val lower = style == "Lower third"
    val unit = minOf(w, h)
    val bw = if (lower) minOf(.8f * w, 1.12f * unit) else .8f * w
    val bh = .2f * unit
    val count = canvas.save()
    canvas.clipRect(0f, 0f, w, h)
    if (key.opacity < 100) canvas.saveLayerAlpha(0f, 0f, w, h, key.opacity * 255 / 100)
    canvas.translate((if (lower) .1f * w + bw / 2 else w / 2) + w * key.x / 100,
        h * ((if (lower) .8f else .5f) + key.y / 100f))
    canvas.rotate(key.rotation.toFloat())
    canvas.scale(key.scale / 100f, key.scale / 100f)
    canvas.translate(-bw / 2, -bh / 2)
    val mw = bw * key.width / 100
    val mh = bh * key.height / 100
    if (mask == "Rectangle") canvas.clipRect(0f, (bh - mh) / 2, mw, (bh + mh) / 2)
    if (mask == "Ellipse") canvas.clipPath(Path().apply {
        addOval((bw - mw) / 2, (bh - mh) / 2, (bw + mw) / 2, (bh + mh) / 2, Path.Direction.CW)
    })
    val ink = Paint(Paint.ANTI_ALIAS_FLAG)
    val accent = Color.parseColor(color)
    if (lower) {
        ink.color = Color.argb(235, 18, 17, 24)
        canvas.drawRect(0f, 0f, bw, bh, ink)
        ink.color = accent
        canvas.drawRect(0f, 0f, unit * .012f, bh, ink)
    }
    val face = when (font) {
        "Mono" -> Typeface.MONOSPACE
        "Serif" -> Typeface.SERIF
        else -> Typeface.DEFAULT
    }
    fun line(content: String, center: Float, size: Float, tint: Int, bold: Boolean) {
        ink.color = tint
        ink.typeface = Typeface.create(face, if (bold) Typeface.BOLD else Typeface.NORMAL)
        ink.textSize = size
        val pad = if (lower) unit * .04f else 0f
        val width = ink.measureText(content)
        if (width > bw - 2 * pad) ink.textSize = size * (bw - 2 * pad) / width
        val left = if (lower) pad else (bw - ink.measureText(content)) / 2
        canvas.drawText(content, left, center - (ink.ascent() + ink.descent()) / 2, ink)
    }
    line(text, bh * (if (detail.isEmpty()) .5f else .34f), unit * (if (lower) .064f else .083f),
        if (lower) Color.WHITE else accent, true)
    if (detail.isNotEmpty()) line(detail, bh * .73f, unit * .04f, if (lower) accent else Color.WHITE, false)
    canvas.restoreToCount(count)
}
