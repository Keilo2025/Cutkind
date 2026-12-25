// SPDX-License-Identifier: GPL-3.0-or-later
package org.cutkind.editor

import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.*
import org.junit.Assert.*
import org.junit.Test

class GraphicTest {
    @Test fun graphicTimingAndValidation() {
        val fixture = javaClass.getResourceAsStream("/graphics.json")!!.bufferedReader().use {
            Json.parseToJsonElement(it.readText()).jsonObject
        }
        val graphics = Json.decodeFromJsonElement<List<Graphic>>(fixture.getValue("graphics"))
        val n = fixture.getValue("sampleFrame").jsonPrimitive.int
        val expected = Json.decodeFromJsonElement<GraphicKey>(fixture.getValue("expected"))
        val item = graphics.graphicAt(n)!!
        assertEquals(expected, item.at(n - item.start))
        assertEquals(10, item.at(19).x)
        assertEquals(listOf(0, 5, 10), item.put(expected).keys.map { it.frame })
        for (f in fixture.getValue("emptyFrames").jsonArray) assertNull(graphics.graphicAt(f.jsonPrimitive.int))
        val timeline = Timeline(graphics = graphics).revised()
        assertEquals(9, timeline.version)
        assertEquals(timeline, Json.decodeFromString<Timeline>(Json.encodeToString(timeline)).checked())
        assertEquals(1, timeline.copy(graphics = emptyList()).revised().version)
        assertThrows(IllegalArgumentException::class.java) { listOf(item, item).validateGraphics() }
        assertThrows(IllegalArgumentException::class.java) { listOf(item.copy(frames = 10)).validateGraphics() }
        assertThrows(IllegalArgumentException::class.java) { listOf(item.put(expected.copy(width = -1))).validateGraphics() }
    }
}
