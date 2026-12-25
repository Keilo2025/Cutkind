// SPDX-License-Identifier: GPL-3.0-or-later
package org.cutkind.editor

import java.util.UUID
import kotlinx.serialization.json.*
import org.junit.Assert.*
import org.junit.Test

class VolumeLineTest {
    @Test fun volumeDragsPreserveTimingAndFades() {
        val fixture = Json.parseToJsonElement(checkNotNull(javaClass.getResourceAsStream("/volume-line.json"))
            .bufferedReader().use { it.readText() }).jsonObject
        fun JsonObject.int(key: String) = getValue(key).jsonPrimitive.int
        assertEquals(FPS, fixture.int("fps"))
        val source = Source("${UUID.randomUUID()}.m4a", "Tone", Kind.AUDIO, us(fixture.int("frames")), true)
        val audio = Clip(source, 0, 0, sound = Sound(fadeIn = 5, fadeOut = 4))
        var project = Timeline(clips = listOf(audio)).checked()
        assertEquals(fixture.int("initial"), audio.sound.volume)
        for (step in fixture.getValue("drags").jsonArray) {
            val sound = project.clips.single().sound
            val level = sound.draggedVolume(step.jsonObject.int("dy").toFloat())
            project = project.replace(audio.copy(sound = sound.copy(volume = level)))
            val expected = step.jsonObject.int("volume")
            assertEquals(if (expected > 200) 11 else 1, project.version)
            assertEquals(audio.copy(sound = audio.sound.copy(volume = expected)), project.clips.single())
            assertEquals(expected / 100.0, project.clips.single().sound.gain(30.0, audio.frames), 0.0001)
            assertEquals(fixture.int("frames"), project.duration)
        }
        assertThrows(IllegalArgumentException::class.java) {
            project.replace(audio.copy(sound = audio.sound.copy(volume = 401)))
        }
    }
}
