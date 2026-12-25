// SPDX-License-Identifier: GPL-3.0-or-later
package org.cutkind.editor

import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import org.junit.Assert.*
import org.junit.Test

class MixerTest {
    @Serializable
    data class Fixture(val fps: Int, val frames: Int, val sampleRate: Int, val period: Int,
                       val speechStart: Int, val speechEnd: Int, val mixer: Mixer, val musicGain: List<List<Double>>)

    @Test fun mixOnAbsoluteFrames() {
        val data = checkNotNull(javaClass.getResourceAsStream("/mixer.json")).bufferedReader().use { it.readText() }
        val f = Json.decodeFromString<Fixture>(data)
        assertEquals(FPS, f.fps)
        val source = Source("00000000-0000-0000-0000-000000000000.mp4", "Signal", Kind.VIDEO, us(f.frames * 2), true)
        val music = Clip(source, 0, 0, frames = f.frames, stream = Stream.SOUND)
        val speech = Clip(source, 1, 0, first = f.frames, frames = f.frames)
        val original = Timeline(clips = listOf(music, speech)).revised()
        val project = original.withMixer(f.mixer)
        assertEquals(project, Json.decodeFromString<Timeline>(Json.encodeToString(project)))
        assertEquals(original, project.withMixer(Mixer()))
        val curves = f.mixer.curves(project) { clip ->
            assertEquals(speech, clip)
            FloatArray(clip.frames) { if (it in f.speechStart until f.speechEnd) .1f else 0f }
        }
        for ((frame, gain) in f.musicGain) {
            assertEquals(gain, curves.getValue(music.id)[frame.toInt()].toDouble(), .00001)
        }
        val muted = project.update(project.track(1).copy(muted = true))
        val quiet = f.mixer.curves(muted) { error("Muted track analysed") }
        assertEquals(.45f, quiet.getValue(music.id)[30], .0001f)
        assertEquals(.2f, TrackMix(noise = 80).cleanup(floatArrayOf(.001f))[0], .0001f)
        assertEquals(.5f, TrackMix(speech = true).cleanup(floatArrayOf(.5f))[0], .0001f)
        val point = VolumeKey(2, 50)
        assertThrows(IllegalArgumentException::class.java) { TrackMix(keys = listOf(point, point)).validate() }
        assertThrows(IllegalArgumentException::class.java) { project.withMixer(f.mixer.copy(duck = 101)) }
        assertThrows(IllegalArgumentException::class.java) { project.copy(version = 1).checked() }
    }
}
