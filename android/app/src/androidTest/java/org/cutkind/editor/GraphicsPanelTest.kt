// SPDX-License-Identifier: GPL-3.0-or-later
package org.cutkind.editor

import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.*
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createComposeRule
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test

class GraphicsPanelTest {
    @get:Rule val ui = createComposeRule()

    @Test fun lowerThirdAndMask() {
        val source = Source("sample.mp4", "Sample", Kind.VIDEO, 4_000_000L, false)
        val timeline = Timeline(clips = listOf(Clip(source, 1, 0)))
        var saved: Graphic? = null
        ui.setContent {
            var guides by remember { mutableStateOf(false) }
            MaterialTheme {
                GraphicsPanel(timeline, 15, guides, { guides = it }, {}) { graphics, _ -> saved = graphics.single() }
            }
        }
        ui.onNodeWithText("Name or title").performScrollTo().performTextInput("Maya")
        ui.onNodeWithContentDescription("Safe margins").performScrollTo().performClick().assertIsOn()
        ui.onNodeWithContentDescription("Increase Frame").performScrollTo().performClick()
        ui.onNodeWithText("Ellipse").performScrollTo().performClick()
        ui.onNodeWithContentDescription("Decrease Width (%)").performScrollTo().performClick()
        ui.onNodeWithText("Apply").performClick()
        ui.runOnIdle {
            val item = checkNotNull(saved)
            assertEquals("Maya", item.text)
            assertEquals("Ellipse", item.mask)
            assertEquals(15, item.start)
            assertEquals(90, item.frames)
            assertEquals(100, item.at(0).width)
            assertEquals(99, item.at(1).width)
        }
    }
}
