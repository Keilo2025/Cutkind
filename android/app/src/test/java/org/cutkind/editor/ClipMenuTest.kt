// SPDX-License-Identifier: GPL-3.0-or-later
package org.cutkind.editor

import java.util.UUID
import kotlinx.serialization.json.*
import org.junit.Assert.*
import org.junit.Test

class ClipMenuTest {
    private val data = Json.parseToJsonElement(
        checkNotNull(javaClass.getResourceAsStream("/clip-menu.json")).bufferedReader().use { it.readText() }
    ).jsonObject
    private fun value(key: String) = data.getValue(key).jsonPrimitive.int
    private val movie = Source("${UUID.randomUUID()}.mp4", "Video", Kind.VIDEO, us(value("frames")), true)

    @Test fun splitAndDipAtCut() {
        val original = Timeline().add(listOf(movie))
        val edit = original.split(original.clips.single().id, value("cut"))
        val second = edit.clips.last()
        assertEquals(value("tail"), second.frames)
        val join = Join(data.getValue("transition").jsonPrimitive.content, value("overlap"))
        val joined = edit.transition(second, join)
        assertEquals(value("incomingStart"), joined.clips.last().start)
        assertEquals(value("joinedFrames"), joined.duration)
        assertEquals(joined.duration, joined.picture().sumOf { it.frames })
        assertEquals(value("cut") + join.frames / 2, joined.picture().last().first)
        assertEquals(edit, joined.transition(joined.clips.last(), null))
        assertFalse(joined.canSplit(joined.clips.last(), value("cut") - 1))
    }

    @Test fun extractOnceWithTrimAndEffect() {
        val bed = movie.copy(file = "${UUID.randomUUID()}.m4a", kind = Kind.AUDIO)
        val clip = Clip(movie, 1, 2, 3, 47, sound = Sound(volume = 73, effect = "room"))
        val original = Timeline(clips = listOf(clip, Clip(bed, 0, 0))).checked()
        val edit = original.extractAudio(clip.id)
        assertEquals(4, edit.tracks.size)
        val audio = edit.clips.last()
        assertEquals(3, audio.track)
        assertEquals(clip.sound, audio.sound)
        assertEquals(clip.start, audio.start)
        assertEquals(clip.first, audio.first)
        assertEquals(clip.frames, audio.frames)
        assertEquals(clip.id, edit.picture().single { it.clip != null }.clip?.id)
        assertEquals(listOf(audio), edit.audible().flatten().filter { it.source == movie })
        assertThrows(IllegalArgumentException::class.java) { edit.extractAudio(clip.id) }
        val cut = edit.split(audio.id, 20)
        val join = cut.transition(cut.clips.last(), Join("equalPower", 8))
        assertEquals(3, join.audible().size)
        assertEquals(join, Json.decodeFromString<Timeline>(Json.encodeToString(Timeline.serializer(), join)).checked())
    }
}
