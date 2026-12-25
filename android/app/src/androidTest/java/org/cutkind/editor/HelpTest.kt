// SPDX-License-Identifier: GPL-3.0-or-later
package org.cutkind.editor

import android.app.Application
import android.graphics.Bitmap
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.ui.Modifier
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.test.platform.app.InstrumentationRegistry
import java.io.File
import java.util.UUID
import org.junit.Rule
import org.junit.Test

class HelpTest {
    @get:Rule val ui = createComposeRule()
    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private val app = instrumentation.targetContext.applicationContext as Application

    private fun launch(): Editor {
        val store = ProjectStore(app, File(app.cacheDir, UUID.randomUUID().toString()))
        lateinit var editor: Editor
        ui.runOnUiThread { editor = Editor(app, store) }
        ui.setContent {
            MaterialTheme(colorScheme = CutkindColors) {
                Surface(Modifier.fillMaxSize(), color = Ink) { Cutkind(editor) }
            }
        }
        ui.waitUntil(30_000) { editor.busy == null }
        return editor
    }

    @Test fun offlineGuide() {
        val fixture = instrumentation.context.assets.open("help.json").bufferedReader().use {
            org.json.JSONObject(it.readText())
        }
        val topics = HelpTopic.read(app.assets)
        org.junit.Assert.assertEquals(fixture.getString("first"), topics.first().id)
        org.junit.Assert.assertEquals(fixture.getString("last"), topics.last().id)
        val search = fixture.getString("search").uppercase()
        val match = topics.single { it.matches(search) }
        org.junit.Assert.assertEquals(fixture.getString("match"), match.id)
        for (topic in topics) {
            check(topic.instructions.size >= 3 && !topic.matches("Finder"))
            app.assets.open(topic.screenshot).use { check(android.graphics.BitmapFactory.decodeStream(it) != null) }
        }
        val editor = launch()
        ui.onNodeWithText("Cutkind Help").performScrollTo().performClick()
        ui.onNode(hasSetTextAction()).performTextInput(search)
        ui.onNodeWithText(match.title).performClick()
        ui.waitUntil(20_000) { ui.onAllNodesWithText("Enlarge screenshot").fetchSemanticsNodes().isNotEmpty() }
        ui.onNodeWithText("Enlarge screenshot").performScrollTo().performClick()
        ui.onNodeWithContentDescription("Back to steps").performClick()
        ui.onNodeWithContentDescription("All topics").performClick()
        ui.onNodeWithText(match.title).assertExists()
        ui.onNodeWithText("Done").performClick()
        ui.onNodeWithText("Try a sample edit").performScrollTo().performClick()
        ui.waitUntil(60_000) { editor.busy == null && editor.timeline.clips.size == 2 }
        val before = editor.timeline
        ui.onNodeWithContentDescription("Project menu").performClick()
        ui.onNodeWithText("Cutkind Help").performClick()
        ui.onNodeWithText(topics.first().title).assertExists()
        ui.onNodeWithText("Done").performClick()
        org.junit.Assert.assertEquals(before, editor.timeline)
    }

    // Run only on an isolated emulator with -Pandroid.testInstrumentationRunnerArguments.guideShots=true
    @Test fun guideScreenshots() {
        org.junit.Assume.assumeTrue(InstrumentationRegistry.getArguments().getString("guideShots") == "true")
        val editor = launch()
        fun capture(name: String) {
            ui.waitForIdle()
            instrumentation.uiAutomation.waitForIdle(500, 10000)
            val bitmap = instrumentation.uiAutomation.takeScreenshot()
            File(app.cacheDir, "guide-$name.png").outputStream().use {
                check(bitmap.compress(Bitmap.CompressFormat.PNG, 100, it))
            }
            bitmap.recycle()
        }
        fun click(name: String) = ui.onNodeWithText(name).performScrollTo().performClick()
        click("Try a sample edit")
        ui.waitUntil(60_000) { editor.busy == null && editor.timeline.clips.size == 2 }
        ui.waitUntil(60_000) { ui.runOnUiThread { editor.player?.playbackState == androidx.media3.common.Player.STATE_READY } }
        capture("editor")
        for (name in listOf("Trim", "Captions", "Graphics", "Markers", "Color")) {
            click(name)
            if (name == "Color") {
                ui.waitUntil(30_000) { ui.onAllNodesWithContentDescription("Scope").fetchSemanticsNodes().isNotEmpty() }
            }
            capture(if (name == "Markers") "rhythm" else name.lowercase())
            when (name) {
                "Captions", "Graphics" -> ui.onNodeWithText("Cancel").performClick()
                "Color" -> ui.onNodeWithContentDescription("Cancel").performClick()
                else -> ui.onNodeWithContentDescription("Close").performClick()
            }
        }
        ui.onNodeWithText("Export").performClick()
        ui.waitUntil(30_000) { ui.onAllNodesWithText("Save to Files").fetchSemanticsNodes().isNotEmpty() }
        capture("export")
    }
}
