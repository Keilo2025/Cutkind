// SPDX-License-Identifier: GPL-3.0-or-later
package org.cutkind.editor

import java.util.UUID
import kotlinx.serialization.json.Json
import kotlinx.serialization.encodeToString
import org.junit.Assert.*
import org.junit.Test

class TimelineTest {
    private val movie = Source("${UUID.randomUUID()}.mp4", "Video", Kind.VIDEO, 6_000_000, true)
    private val music = Source("${UUID.randomUUID()}.m4a", "Audio", Kind.AUDIO, 9_000_000, true)
    private val base = Timeline().add(listOf(movie, music))
    private val first = base.clips.first()

    @Test fun durationUsesFurthestEndAndThirtyFps() {
        assertEquals(270, base.duration)
        assertEquals(180, movie.frames)
        assertEquals(1_000_000L, us(30))
        assertEquals("01:02:03", timecode(1863))
        assertEquals(listOf(180, 90), base.picture().map { it.frames })
        assertNull(base.picture().last().clip)
    }

    @Test fun trimPreservesPositionAndClampsFades() {
        val clip = first.copy(sound = Sound(fadeIn = 80, fadeOut = 50)).trim(30, 70)
        assertEquals(30, clip.start)
        assertEquals(40, clip.frames)
        assertEquals(40, clip.sound.fadeIn)
        assertEquals(40, clip.sound.fadeOut)
        assertEquals(30, clip.first)
        assertEquals(first.source, clip.source)
    }

    @Test fun splitLeavesOtherLanesAloneAndRespectsSourceOffsets() {
        val cut = base.replace(first.trim(15, 160)).split(first.id, 60)
        assertEquals(listOf(15, 60), cut.onTrack(1).map { it.first })
        assertEquals(listOf(45, 100), cut.onTrack(1).map { it.frames })
        assertEquals(base.onTrack(0), cut.onTrack(0))
        assertThrows(IllegalArgumentException::class.java) { base.split(first.id, 180) }
        assertThrows(IllegalArgumentException::class.java) { base.split(first.id, 0) }
    }

    @Test fun upperTrackRevealsUnderlyingVideoAtCorrectFrame() {
        val over = Clip(movie, 2, 30, 5, 60)
        val edit = base.copy(clips = base.clips + over).checked()
        assertEquals(listOf(30, 60, 90, 90), edit.picture().map { it.frames })
        assertEquals(listOf(0, 5, 90, 0), edit.picture().map { it.first })
        assertEquals(3, edit.audible().size)
        assertEquals(base.picture(), edit.update(Track(2, false, hidden = true)).picture())
        assertEquals(2, edit.update(Track(2, false, muted = true)).audible().size)
        assertEquals(2, edit.replace(over.copy(sound = Sound(muted = true))).audible().size)
    }

    @Test fun rejectOverlapInvalidSourceAndFutureProject() {
        assertThrows(IllegalArgumentException::class.java) { base.replace(first.copy(first = 1)) }
        assertThrows(IllegalArgumentException::class.java) { base.replace(first.copy(track = 0)) }
        assertThrows(IllegalArgumentException::class.java) { base.replace(first.copy(start = Int.MAX_VALUE)) }
        assertThrows(IllegalArgumentException::class.java) { base.copy(version = 2).checked() }
        assertThrows(IllegalArgumentException::class.java) { base.add(listOf(movie.copy(file = "../secret"))) }
        assertThrows(IllegalArgumentException::class.java) {
            base.add(listOf(movie)).replace(first.copy(start = 1))
        }
    }

    @Test fun independentPositionsSurviveSaveAndReorder() {
        val edit = base.addTrack(true).add(listOf(music), 3).split(first.id, 45)
        val reordered = edit.swap(edit.onTrack(1).first(), 1)
        assertEquals(listOf(135, 45), reordered.onTrack(1).map { it.frames })
        assertEquals(listOf(0, 135), reordered.onTrack(1).map { it.start })
        assertEquals(reordered, Json.decodeFromString<Timeline>(Json.encodeToString(reordered)).checked())
        assertEquals(listOf(movie.file, music.file).toSet(), reordered.files.toSet())
    }

    @Test fun volumeAndFades() {
        val sound = Sound(volume = 200, fadeIn = 30, fadeOut = 60)
        assertEquals(0.0, sound.gain(0.0, 180), 0.001)
        assertEquals(1.0, sound.gain(15.0, 180), 0.001)
        assertEquals(2.0, sound.gain(30.0, 180), 0.001)
        assertEquals(1.0, sound.gain(150.0, 180), 0.001)
        assertEquals(0.0, sound.copy(muted = true).gain(90.0, 180), 0.001)
    }
}
