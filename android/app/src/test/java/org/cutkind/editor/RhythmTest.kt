// SPDX-License-Identifier: GPL-3.0-or-later
package org.cutkind.editor

import java.util.UUID
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.*
import org.junit.Assert.*
import org.junit.Test

class RhythmTest {
    private val data = Json.parseToJsonElement(
        checkNotNull(javaClass.getResourceAsStream("/rhythm.json")).bufferedReader().use { it.readText() }
    ).jsonObject
    private fun value(key: String) = data.getValue(key).jsonPrimitive.int
    private fun values(key: String) = data.getValue(key).jsonArray.map { it.jsonPrimitive.int }
    private val source = Source("${UUID.randomUUID()}.mp4", "Test", Kind.VIDEO, us(value("sourceFrames")), true)
    private val clip = Clip(source, 1, 0)
    private val keys = Json.decodeFromJsonElement<List<SpeedKey>>(data.getValue("keys"))
    private val freeze = Freeze(value("freezeAt"), value("freezeFrames"))
    private val initial = Timeline(clips = listOf(clip))
    private val edited = initial.retime(clip, keys, freeze)

    @Test fun sharedTimingAndBeats() {
        val motion = edited.clips.single().timing!!
        assertEquals(values("outputEnds"), motion.spans.map { it.end })
        assertEquals(value("duration"), edited.duration)
        val beats = edited.addBeats(value("origin"), value("bpm"))
        assertEquals(values("markers"), beats.markers)
        assertEquals(beats, beats.addBeats(value("origin"), value("bpm")))
        val groups = beats.picture().single().motionGroups()
        assertEquals(3, groups.size)
        assertEquals(freeze.frames, groups[1].single().frames)
        assertEquals(0, groups[1].single().count)
        assertEquals(source.frames, groups.flatten().sumOf { it.count })
        assertEquals(beats.duration, groups.flatten().sumOf { it.frames })
        assertEquals(beats, Json.decodeFromString<Timeline>(Json.encodeToString(beats)).checked())
        assertEquals(initial, edited.retime(edited.clips.single(), emptyList(), null))
    }

    @Test fun splitsAndTrimsPreserveFrozenFrameAndRamp() {
        for (at in 1 until edited.duration) {
            val cut = edited.split(clip.id, at)
            assertEquals(at, cut.clips.last().first)
            assertEquals(cut, cut.retime(cut.clips.last(), keys, freeze))
            assertEquals(edited.duration, cut.duration)
            val groups = cut.picture().flatMap { it.motionGroups().flatten() }
            assertEquals(edited.duration, groups.sumOf { it.frames })
            assertEquals(freeze.frames, groups.filter { it.count == 0 }.sumOf { it.frames })
            assertEquals(edited.clips.single().trim(at, edited.duration).copy(id = cut.clips.last().id), cut.clips.last())
        }
    }

    @Test fun retimeAnExistingTrimAndReset() {
        val trim = clip.trim(7, 38)
        val project = initial.replace(trim)
        val edit = project.retime(trim, listOf(SpeedKey(8, 50)), Freeze(0, 3))
        assertEquals(65, edit.clips.first().frames)
        assertEquals(7, edit.picture().last().motionGroups().first().single().source)
        assertEquals(project, edit.retime(edit.clips.first(), emptyList(), null))
        val last = edit.clips.first().trim(3, 65)
        assertEquals(10, last.start)
        assertEquals(7, last.timing!!.sourceAt(last.first))
    }

    @Test fun rippleAndExtractedSoundStayIndependent() {
        val next = clip.copy(id = "next", start = clip.end + 2)
        val separate = Timeline(clips = listOf(clip, next)).extractAudio(clip.id)
        val stretched = separate.retime(separate.clips.first(), listOf(SpeedKey(0, 25)), null)
        assertEquals(clip.frames * 4, stretched.clips.first().frames)
        assertEquals(clip.frames * 4 + 2, stretched.clips[1].start)
        assertEquals(clip.frames, stretched.clips.last().frames)
        val extracted = edited.extractAudio(clip.id)
        assertEquals(extracted.clips.first().timing, extracted.clips.last().timing)
        val mid = initial.toggleMarker(10).toggleMarker(20)
        assertEquals(10, mid.nearestMarker(15))
        assertEquals(20, mid.toggleMarker(10).nearestMarker(15))
        assertEquals(10, mid.toggleMarker(0).nearestMarker(1, clip))
    }

    @Test fun animationsAndTemplateValidation() {
        val cue = data.getValue("caption").jsonObject
        val start = cue.getValue("start").jsonPrimitive.int
        val c = CaptionCue(start, cue.getValue("end").jsonPrimitive.int - start, cue.getValue("text").jsonPrimitive.content)
        val track = CaptionTrack(cues = listOf(c), animation = cue.getValue("animation").jsonPrimitive.content)
        assertEquals(data.getValue("captionAlpha").jsonArray.map { it.jsonPrimitive.float },
            values("captionFrames").map { track.alpha(c, it, edited.duration) })
        assertEquals(.3f, track.copy(animation = "Pop").alpha(c, start, edited.duration))
        assertEquals(1f, track.copy(animation = "None", preset = "Punch").alpha(c, start, edited.duration))
        assertEquals(1f, track.alpha(c.copy(frames = 2), start, edited.duration))
        val title = Title(2, 18, "Title", Title.styles.getValue("Editorial"))
        val layer = Adjustment(1, 10)
        val result = edited.copy(captions = track, titles = listOf(title), adjustments = listOf(layer)).revised()
        assertEquals(result, Json.decodeFromString<Timeline>(Json.encodeToString(result)).checked())
        assertThrows(IllegalArgumentException::class.java) { result.copy(version = 1).checked() }
        assertThrows(IllegalArgumentException::class.java) {
            result.copy(titles = listOf(title, title.copy(id = "second", start = 17, end = 29))).checked()
        }
        result.copy(titles = listOf(title, title.copy(id = "second", start = 18, end = 52))).checked()
        assertThrows(IllegalArgumentException::class.java) { result.copy(adjustments = listOf(layer.copy(amount = 101))).checked() }
        assertThrows(IllegalArgumentException::class.java) { result.copy(markers = listOf(5, 5)).checked() }
        assertThrows(IllegalArgumentException::class.java) { result.addBeats(1, 301) }
        assertThrows(IllegalArgumentException::class.java) { initial.retime(clip, keys.reversed(), freeze) }
        assertThrows(IllegalArgumentException::class.java) { initial.retime(clip, listOf(SpeedKey(0, 24)), null) }
        assertThrows(IllegalArgumentException::class.java) { initial.retime(clip, keys, Freeze(0, 301)) }
    }
}
