// SPDX-License-Identifier: GPL-3.0-or-later
package org.cutkind.editor

import java.util.UUID
import kotlinx.serialization.Serializable
import kotlin.math.roundToInt

@Serializable data class SpeedKey(val frame: Int, val speed: Int)
@Serializable data class Freeze(val frame: Int, val frames: Int = FPS)

// Source offsets are absolute in the file, output offsets relative to the timing map.
// The freeze has no input duration. It holds the frame *at* its source offset.
data class Motion(val source: Int, val count: Int, val start: Int, val end: Int) {
    val frames get() = end - start
    fun sourceAt(frame: Int) = source + ((frame - start).toLong() * count / frames).toInt()
}

@Serializable
data class Timing(
    val sourceStart: Int, val sourceFrames: Int,
    val keys: List<SpeedKey> = emptyList(), val freeze: Freeze? = null
) {
    val spans: List<Motion> by lazy {
        require(sourceStart >= 0 && sourceFrames in 1..LIMIT && sourceStart <= LIMIT - sourceFrames)
        require(keys.size <= 64 && keys.zipWithNext().all { (a, b) -> a.frame < b.frame })
        require(keys.all { it.frame in 0..sourceFrames && it.speed in 25..400 })
        freeze?.let { require(it.frame in 0 until sourceFrames && it.frames in 1..300) }
        val cuts = sortedSetOf(0, sourceFrames)
        keys.forEach { cuts.add(it.frame) }
        freeze?.let { cuts.add(it.frame) }
        var exact = 0.0
        var end = 0
        buildList {
            for ((a, b) in cuts.zipWithNext()) {
                if (freeze?.frame == a) {
                    add(Motion(sourceStart + a, 0, end, end + freeze.frames))
                    exact += freeze.frames
                    end += freeze.frames
                }
                val parts = if (speedAt(a.toDouble()) == speedAt(b.toDouble())) 1
                    else ((b - a) / 6).coerceIn(1, 60)
                for (i in 0 until parts) {
                    val x = a + i * (b - a) / parts
                    val y = a + (i + 1) * (b - a) / parts
                    exact += 100.0 * (y - x) / speedAt((x + y) / 2.0)
                    val next = maxOf(end + 1, exact.roundToInt())
                    add(Motion(sourceStart + x, y - x, end, next))
                    end = next
                }
            }
        }
    }
    val duration get() = spans.last().end

    fun speedAt(frame: Double): Double {
        val left = keys.lastOrNull { it.frame <= frame } ?: return keys.firstOrNull()?.speed?.toDouble() ?: 100.0
        val right = keys.firstOrNull { it.frame > frame } ?: return left.speed.toDouble()
        return left.speed + (right.speed - left.speed) * (frame - left.frame) / (right.frame - left.frame)
    }

    fun sourceAt(frame: Int): Int = if (frame >= duration) sourceStart + sourceFrames
        else spans.first { it.end > frame }.sourceAt(frame)

    fun outputAt(source: Int): Int {
        if (source >= sourceStart + sourceFrames) return duration
        val part = spans.first { it.source >= source || it.source + it.count > source }
        return if (part.count == 0) part.start else
            part.start + ((source - part.source).toLong() * part.frames / part.count).toInt()
    }

    fun withKey(key: SpeedKey) = copy(keys = (keys.filterNot { it.frame == key.frame } + key).sortedBy { it.frame })
}

val Clip.originalTiming get() = timing ?: Timing(first, frames)
val Clip.trimLimit get() = timing?.duration ?: source.frames

fun Timeline.retime(clip: Clip, keys: List<SpeedKey>, freeze: Freeze?): Timeline {
    require(clip in clips && !clip.audioOnly && clip.source.kind == Kind.VIDEO)
    val old = clip.originalTiming
    if (old.keys == keys && old.freeze == freeze) return this
    val next = old.copy(keys = keys, freeze = freeze)
    val from = if (clip.timing == null || clip.first == 0) old.sourceStart else old.sourceAt(clip.first)
    val to = if (clip.timing == null) old.sourceStart + old.sourceFrames
        else maxOf(from + 1, old.sourceAt(clip.first + clip.frames))
    val reset = keys.isEmpty() && freeze == null
    val first = if (reset) from else next.outputAt(from)
    val frames = if (reset) to - from else maxOf(1, next.outputAt(to) - first)
    val delta = frames - clip.frames
    return copy(clips = clips.map {
        when {
            it.id == clip.id -> it.copy(timing = if (reset) null else next, first = first,
                frames = frames, sound = it.sound.trimmed(frames))
            it.track == clip.track && it.start > clip.start -> it.copy(start = it.start + delta)
            else -> it
        }
    }).revised()
}

fun Timeline.toggleMarker(frame: Int): Timeline {
    require(frame in 0 until duration)
    return copy(markers = if (frame in markers) markers - frame else (markers + frame).sorted()).revised()
}

fun Timeline.addBeats(origin: Int, bpm: Int): Timeline {
    require(origin in 0 until duration && bpm in 30..300)
    val beats = markers.toSortedSet()
    var i = 0
    while (true) {
        val frame = origin + (i++ * 60 * FPS + bpm / 2) / bpm
        if (frame >= duration) break
        beats.add(frame)
        require(beats.size <= 10_000) { "Use fewer beats. The limit is 10,000 markers." }
    }
    return copy(markers = beats.toList()).revised()
}

fun Timeline.nearestMarker(frame: Int, split: Clip? = null): Int? {
    val first = if (split == null) 0 else split.start + split.overlap + 1
    val end = if (split == null) duration else split.end - (outgoing(split)?.frames ?: 0)
    return markers.asSequence().filter { it in first until end }.minByOrNull { kotlin.math.abs(it - frame) }
}

@Serializable
data class Title(
    val start: Int, val end: Int, val text: String, val format: CaptionFormat,
    val id: String = UUID.randomUUID().toString()
) {
    companion object {
        val styles = mapOf(
            "Headline" to CaptionFormat(size = 160, background = false, position = "Middle"),
            "Lower third" to CaptionFormat(size = 110, alignment = "Left"),
            "Editorial" to CaptionFormat(font = "Serif", size = 140, background = false,
                textColor = "#ffe59a", position = "Top")
        )
    }
}

@Serializable
data class Adjustment(
    val start: Int, val end: Int, val effect: String = "mono", val amount: Int = 100,
    val id: String = UUID.randomUUID().toString()
) {
    companion object {
        val names = mapOf("mono" to "Black & white", "sepia" to "Sepia", "invert" to "Negative")
        fun defaultAmount(effect: String) = if (effect == "sepia") 85 else 100
    }
}

fun Timeline.validateRhythm() {
    require(markers.size <= 10_000 && markers.all { it in 0 until LIMIT } &&
        markers.zipWithNext().all { (a, b) -> a < b }) { "Check marker order and the 10,000 marker limit." }
    require(titles.distinctBy { it.id }.size == titles.size && titles.all {
        it.start in 0 until it.end && it.end <= LIMIT && it.id.length in 1..64 &&
            it.text.isNotBlank() && it.text.length <= 500 && '\u0000' !in it.text && it.format.valid()
    } && titles.zipWithNext().all { (a, b) -> a.end <= b.start }) {
        "Check title text, timing and formatting. Titles can’t overlap."
    }
    require(adjustments.size <= 64 && adjustments.distinctBy { it.id }.size == adjustments.size &&
        adjustments.all { it.start in 0 until it.end && it.end <= LIMIT && it.id.length in 1..64 &&
            it.amount in 0..100 && it.effect in Adjustment.names }) { "Check adjustment layers. The limit is 64." }
}
