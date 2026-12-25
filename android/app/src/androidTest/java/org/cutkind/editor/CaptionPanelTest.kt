// SPDX-License-Identifier: GPL-3.0-or-later
package org.cutkind.editor

import androidx.compose.material3.MaterialTheme
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.test.platform.app.InstrumentationRegistry
import kotlinx.serialization.json.Json
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test

class CaptionPanelTest {
    @get:Rule val ui = createComposeRule()

    @Test fun correctLineFromGap() {
        val assets = InstrumentationRegistry.getInstrumentation().context.assets
        val original = assets.open("captions.json").bufferedReader().use {
            Json.decodeFromString<CaptionTrack>(it.readText())
        }
        val source = Source("sample.mp4", "Sample", Kind.VIDEO, 3_000_000L, false)
        val project = Timeline(clips = listOf(Clip(source, 1, 0)), captions = original)
        var saved: CaptionTrack? = null
        ui.setContent {
            MaterialTheme {
                CaptionPanel(project, 0, {}) { track, _ -> saved = track }
            }
        }
        val line = ui.onNodeWithText(timecode(15))
        line.performScrollTo().performClick().assertIsFocused()
        line.performTextClearance()
        ui.onNodeWithText("Apply").assertIsNotEnabled()
        line.performTextInput("Next line")
        ui.onNodeWithText("Apply").performClick()
        ui.runOnIdle {
            assertEquals(original.copy(cues = listOf(original.cues.first(),
                original.cues.last().copy(text = "Next line"))), saved)
        }
    }

    @Test fun editAppearanceAndTiming() {
        val source = Source("sample.mp4", "Sample", Kind.VIDEO, 3_000_000L, false)
        val project = Timeline(clips = listOf(Clip(source, 1, 0)))
        var saved: CaptionTrack? = null
        ui.setContent {
            MaterialTheme {
                CaptionPanel(project, 15, {}) { track, _ -> saved = track }
            }
        }
        ui.onNodeWithText("Add at playhead").performTextInput("Morning")
        ui.onNodeWithText("Fade").performScrollTo().assertIsDisplayed().performClick()
        ui.onNodeWithText("Mono").performScrollTo().assertIsDisplayed().performClick()
        ui.onNodeWithText("Mono").assertIsSelected()
        ui.onNodeWithContentDescription("Text color Yellow").performScrollTo().assertIsDisplayed().performClick()
        ui.onNodeWithText("ffdc40").assertExists()
        ui.onNodeWithContentDescription("Background").performScrollTo().assertIsDisplayed().performClick()
        ui.onNodeWithContentDescription("Background").assertIsOff()
        ui.onNodeWithText("Top").performScrollTo().assertIsDisplayed().performClick()
        ui.onNodeWithText("Top").assertIsSelected()
        ui.onNodeWithText("Apply").performClick()
        ui.runOnIdle {
            val track = checkNotNull(saved)
            assertEquals("Morning", track.cueAt(15)?.text)
            assertEquals(75, track.cues.single().end)
            assertEquals("Mono", track.format.font)
            assertEquals("Fade", track.animation)
            assertEquals("#ffdc40", track.text)
            assertFalse(track.format.background)
            assertEquals("Top", track.format.position)
        }
    }
}
