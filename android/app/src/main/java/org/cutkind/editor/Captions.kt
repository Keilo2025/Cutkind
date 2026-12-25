// SPDX-License-Identifier: GPL-3.0-or-later
package org.cutkind.editor

import java.util.UUID
import kotlinx.serialization.Serializable

@Serializable
data class CaptionCue(
    val start: Int, val frames: Int, val text: String, val id: String = UUID.randomUUID().toString()
) {
    val end get() = start + frames
}

@Serializable
data class CaptionFormat(
    val font: String = "System", val size: Int = 100, val textColor: String = "",
    val background: Boolean = true, val backgroundColor: String = "",
    val position: String = "Bottom", val alignment: String = "Center"
) {
    companion object {
        val fonts = listOf("System", "Serif", "Mono")
        val positions = listOf("Top", "Middle", "Bottom")
        val alignments = listOf("Left", "Center", "Right")
        val hex = Regex("#[0-9a-fA-F]{6}")
    }

    fun valid() = font in fonts && position in positions && alignment in alignments &&
        size in 50..200 && size % 10 == 0 && listOf(textColor, backgroundColor).all { it.isEmpty() || hex.matches(it) }
}

@Serializable
data class CaptionTrack(
    val visible: Boolean = true, val preset: String = "Clean",
    val format: CaptionFormat = CaptionFormat(), val cues: List<CaptionCue> = emptyList(),
    val animation: String = "Auto"
) {
    companion object { val animations = listOf("Auto", "None", "Fade", "Pop") }

    fun alpha(cue: CaptionCue, frame: Int, duration: Int): Float {
        val length = minOf(cue.end, duration) - cue.start
        val elapsed = frame - cue.start
        if (elapsed !in 0 until length) return 0f
        if (animation == "Fade") {
            val ramp = minOf(6, (length - 1) / 2)
            if (ramp > 0) return minOf(ramp, elapsed, length - 1 - elapsed).toFloat() / ramp
        }
        if (length >= 6 && (animation == "Pop" || (animation == "Auto" && preset == "Punch"))) {
            return minOf(1f, .3f + .7f * elapsed / 4)
        }
        return 1f
    }

    val text get() = format.textColor.ifEmpty { if (preset == "Punch") "#221629" else "#ffffff" }
    val panel get() = format.backgroundColor.ifEmpty { if (preset == "Punch") "#f0b4ca" else "#121118" }

    fun validate() {
        require(preset in listOf("Clean", "Punch") && animation in animations && format.valid()) {
            "Invalid caption formatting."
        }
        val ids = mutableSetOf<String>()
        var end = 0
        for (cue in cues) {
            require(cue.start in end until LIMIT && cue.frames in 1..LIMIT - cue.start &&
                cue.id.length in 1..64 && ids.add(cue.id) && cue.text.isNotBlank() &&
                cue.text.length <= 500 && '\u0000' !in cue.text) {
                "Check caption text and timing. Captions can’t overlap."
            }
            end = cue.end
        }
    }

    fun cueAt(frame: Int): CaptionCue? {
        val i = cues.binarySearch { if (frame < it.start) 1 else if (frame >= it.end) -1 else 0 }
        return cues.getOrNull(i)
    }

    fun newCue(frame: Int, duration: Int): CaptionCue? {
        if (frame !in 0 until duration || cueAt(frame) != null) return null
        val next = cues.firstOrNull { it.start > frame }?.start ?: duration
        return CaptionCue(frame, minOf(duration, next, frame + 2 * FPS) - frame, "")
    }
}
