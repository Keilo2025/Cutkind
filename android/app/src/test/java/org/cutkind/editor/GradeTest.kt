// SPDX-License-Identifier: GPL-3.0-or-later
package org.cutkind.editor

import java.util.UUID
import kotlin.math.abs
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import org.junit.Assert.*
import org.junit.Test

class GradeTest {
    @Serializable
    private data class Fixture(val grade: Grade, val cube: String, val fps: Int, val frames: Int, val tolerance: Int,
                               val input: List<Int>, val inside: List<Int>, val outside: List<Int>)
    private val f = javaClass.getResourceAsStream("/grade.json")!!.bufferedReader().use {
        Json.decodeFromString<Fixture>(it.readText())
    }
    private val g = f.grade.copy(lut = ColorCube.parse(f.cube.byteInputStream(), "swap.cube"))

    @Test fun pixels() {
        val pixels = IntArray(360 * 640)
        val input = (f.input[0] shl 16) or (f.input[1] shl 8) or f.input[2]
        fun check(grade: Grade, top: List<Int>, bottom: List<Int>) {
            pixels.fill(input)
            grade.apply(pixels, 360, 640)
            for ((y, expected) in listOf(192 to top, 448 to bottom)) {
                val color = pixels[360 * y + 180]
                for (c in 0..2) assertTrue(abs((color ushr (16 - c * 8) and 255) - expected[c]) <= 1)
            }
        }
        check(g, f.inside, f.outside)
        check(g.copy(mask = 2, invert = true), f.outside, f.inside)
        check(g.copy(target = 3), f.outside, f.outside)
        check(Grade(), f.outside, f.outside)
    }

    @Test fun project() {
        assertEquals(FPS, f.fps)
        val source = Source("${UUID.randomUUID()}.mp4", "sample", Kind.VIDEO, us(f.frames), true)
        val clip = Clip(source, 1, 0)
        val original = Timeline(clips = listOf(clip))
        val graded = original.replace(clip.copy(grade = g))
        assertEquals(3, graded.version)
        assertEquals(original, graded.replace(clip))
        val split = graded.split(clip.id, 12)
        assertTrue(split.clips.all { it.grade == g })
        assertEquals(f.frames, split.duration)
        assertEquals(split, Json.decodeFromString<Timeline>(Json.encodeToString(split)).checked())
        assertFalse(g.copy(width = 0).valid())
        assertFalse(g.copy(temperature = 101).valid())
        assertFalse(g.copy(lut = g.lut!!.copy(rgb = "")).valid())
        assertTrue(runCatching { graded.copy(version = 1).checked() }.isFailure)
        for (text in listOf("LUT_3D_SIZE 1", f.cube.dropLast(6), f.cube + "0 0 1", f.cube.replace("0 0 1", "NaN 0 1"))) {
            assertTrue(runCatching { ColorCube.parse(text.byteInputStream(), "bad.cube") }.isFailure)
        }
    }
}
