// SPDX-License-Identifier: GPL-3.0-or-later
package org.cutkind.editor

import kotlinx.serialization.Serializable
import kotlin.math.sqrt

@Serializable
data class VolumeKey(val frame: Int, val volume: Int)

@Serializable
data class TrackMix(
    val bus: String = "direct", val volume: Int = 100, val fadeIn: Int = 0, val fadeOut: Int = 0,
    val noise: Int = 0, val speech: Boolean = false, val keys: List<VolumeKey> = emptyList()
) {
    fun validate() {
        require(bus in buses && volume in 0..100 && noise in 0..100)
        require(fadeIn in 0..300 && fadeOut in 0..300)
        require(keys.size <= 5000 && keys.all { it.frame in 0 until LIMIT && it.volume in 0..100 })
        require(keys.zipWithNext().all { (a, b) -> a.frame < b.frame })
    }

    fun automation(frame: Int): Double {
        if (keys.isEmpty()) return 100.0
        val index = keys.binarySearchBy(frame) { it.frame }
        if (index >= 0) return keys[index].volume.toDouble()
        val right = -index - 1
        if (right == 0) return keys.first().volume.toDouble()
        if (right == keys.size) return keys.last().volume.toDouble()
        val a = keys[right - 1]
        val b = keys[right]
        return a.volume + (b.volume - a.volume).toDouble() * (frame - a.frame) / (b.frame - a.frame)
    }

    fun gain(frame: Int, first: Int, end: Int): Double {
        val rise = if (fadeIn > 0) (frame - first).toDouble() / fadeIn else 1.0
        val fall = if (fadeOut > 0) (end - frame).toDouble() / fadeOut else 1.0
        return volume * automation(frame) / 10000 * minOf(rise, fall).coerceIn(0.0, 1.0)
    }

    fun cleanup(levels: FloatArray): FloatArray {
        val gains = FloatArray(levels.size + 1)
        var envelope = 0f
        val reduction = maxOf(noise, if (speech) 60 else 0) / 100f
        for (i in levels.indices) {
            envelope = maxOf(envelope * .84f, levels[i], levels.getOrElse(i + 1) { 0f })
            val open = ((envelope - .003f) / .013f).coerceIn(0f, 1f)
            val compression = if (speech && envelope > .125f) sqrt(.125f / envelope) else 1f
            gains[i] = (1 - reduction * (1 - open)) * compression
        }
        if (levels.isNotEmpty()) gains[levels.size] = gains[levels.lastIndex]
        return gains
    }

    companion object {
        val buses = listOf("direct", "dialogue", "music", "effects")
    }
}

@Serializable
data class Mixer(
    val dialogue: Int = 100, val music: Int = 100, val effects: Int = 100, val duck: Int = 0,
    val tracks: Map<Int, TrackMix> = emptyMap()
) {
    fun validate(ids: IntRange) {
        require(listOf(dialogue, music, effects, duck).all { it in 0..100 })
        tracks.forEach { (id, track) -> require(id in ids); track.validate() }
    }

    fun level(bus: String) = when (bus) {
        "music" -> music
        "dialogue" -> dialogue
        "effects" -> effects
        else -> 100
    }

    private fun markDialogue(activity: FloatArray, frame: Int) {
        for (i in maxOf(0, frame - 3)..minOf(activity.lastIndex, frame + 10)) {
            val strength = if (i < frame) 1 - (frame - i) / 3f else 1 - maxOf(0, i - frame - 1) / 9f
            activity[i] = maxOf(activity[i], strength)
        }
    }

    fun curves(timeline: Timeline, read: (Clip) -> FloatArray): Map<String, FloatArray> {
        if (tracks.isEmpty()) return emptyMap()
        val curves = mutableMapOf<String, FloatArray>()
        val activity = FloatArray(if (duck > 0) timeline.duration + 1 else 0)
        val lanes = timeline.clips.filter { it.hasAudio }.groupBy { it.track }
        for ((id, track) in tracks.entries.sortedByDescending { it.value.bus == "dialogue" }) {
            val lane = lanes[id] ?: continue
            if (timeline.track(id).muted) continue
            val first = lane.minOf { it.start }
            val end = lane.maxOf { it.end }
            val detect = duck > 0 && track.bus == "dialogue" && dialogue > 0
            val clean = track.noise > 0 || track.speech
            val bus = level(track.bus) / 100.0
            for (clip in lane) {
                if (clip.sound.muted || clip.sound.volume == 0) continue
                val levels = if (clean || detect) read(clip) else FloatArray(0)
                val gains = if (clean) track.cleanup(levels) else FloatArray(clip.frames + 1) { 1f }
                for (i in gains.indices) {
                    val frame = clip.start + i
                    gains[i] *= (track.gain(frame, first, end) * bus).toFloat()
                    if (detect && i < clip.frames) {
                        if (levels[i] * gains[i] * clip.sound.gain(i + .5, clip.frames) >= .016)
                            markDialogue(activity, frame)
                    } else if (duck > 0 && track.bus == "music") {
                        gains[i] *= 1 - activity[frame] * duck / 100
                    }
                }
                curves[clip.id] = gains
            }
        }
        return curves
    }
}

fun Timeline.withMixer(value: Mixer): Timeline {
    val normalized = value.copy(tracks = value.tracks.filterValues { it != TrackMix() })
    return copy(mixer = normalized.takeUnless { it == Mixer() }).revised()
}
