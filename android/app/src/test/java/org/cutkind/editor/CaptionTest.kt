// SPDX-License-Identifier: GPL-3.0-or-later
package org.cutkind.editor

import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import org.junit.Assert.*
import org.junit.Test

class CaptionTest {
    private val track = Json.decodeFromString<CaptionTrack>(
        checkNotNull(javaClass.getResourceAsStream("/captions.json")).bufferedReader().use { it.readText() }
    )

    @Test fun boundariesAndRoundtrip() {
        val project = Timeline(captions = track).checked()
        assertNull(track.cueAt(4))
        assertEquals("Hello", track.cueAt(5)?.text)
        assertEquals("Next", track.cueAt(15)?.text)
        assertNull(track.cueAt(25))
        assertEquals(4, track.newCue(1, 30)?.frames)
        assertNull(track.newCue(10, 30))
        assertEquals(project, Json.decodeFromString<Timeline>(Json.encodeToString(project)).checked())
        assertEquals(CaptionTrack(), Json.decodeFromString<Timeline>("{}").checked().captions)
    }

    @Test fun rejectInvalidFormattingAndOverlaps() {
        for (format in listOf(track.format.copy(size = 210), track.format.copy(position = "Outside"),
            track.format.copy(textColor = "green"), track.format.copy(backgroundColor = "#ff"))) {
            assertThrows(IllegalArgumentException::class.java) { track.copy(format = format).validate() }
        }
        val overlap = listOf(track.cues.first(), track.cues.last().copy(start = 12))
        assertThrows(IllegalArgumentException::class.java) { track.copy(cues = overlap).validate() }
    }
}
