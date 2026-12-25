// SPDX-License-Identifier: GPL-3.0-or-later
package org.cutkind.editor

import android.app.Application
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.darkColorScheme
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.media3.common.Player
import androidx.test.platform.app.InstrumentationRegistry
import java.io.File
import java.util.UUID
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test

class RhythmPanelTest {
    @get:Rule val ui = createComposeRule()

    @Test fun editRhythmAndPreview() {
        val instrumentation = InstrumentationRegistry.getInstrumentation()
        val app = instrumentation.targetContext.applicationContext as Application
        val store = ProjectStore(app, File(app.cacheDir, UUID.randomUUID().toString()))
        val assets = instrumentation.context.assets
        val reference = "cutkind-rhythm-source.mp4" in assets.list("").orEmpty()
        val timeline = if (reference) {
            val input = File(store.media, "${UUID.randomUUID()}.mp4")
            assets.open("cutkind-rhythm-source.mp4").use { stream -> input.outputStream().use { stream.copyTo(it) } }
            val clip = Clip(Source(input.name, "Scene", Kind.VIDEO, us(60), true), 1, 0)
            Timeline(clips = listOf(clip)).retime(clip, listOf(SpeedKey(0, 100), SpeedKey(60, 200)), null)
        } else Timeline().add(store.sample())
        store.save(timeline)
        lateinit var editor: Editor
        ui.runOnUiThread { editor = Editor(app, store) }
        ui.setContent { MaterialTheme(colorScheme = darkColorScheme()) { Cutkind(editor) } }
        ui.waitUntil(30_000) { editor.busy == null && editor.timeline.duration > 0 }
        fun click(label: String) = ui.onNodeWithText(label).performScrollTo().performClick()
        fun waitFor(predicate: () -> Boolean) = ui.waitUntil(30_000) { editor.busy == null && predicate() }
        if (reference) {
            ui.runOnUiThread { editor.seek(12) }
            click("Speed")
            click("Add freeze")
            click("Apply")
            waitFor { editor.clip?.timing?.freeze != null }
            assertEquals(30, store.read().clips.first().timing!!.freeze!!.frames)
        }
        click("Markers")
        click("Add beats from playhead")
        waitFor { editor.timeline.markers.isNotEmpty() }
        val markers = store.read().markers
        ui.onNodeWithContentDescription("Undo").performClick()
        waitFor { editor.timeline.markers.isEmpty() }
        ui.onNodeWithContentDescription("Redo").performClick()
        waitFor { editor.timeline.markers == markers }
        click("Titles")
        ui.onNodeWithText("Title text").performTextInput("Cutkind")
        click("Editorial")
        click("Apply")
        waitFor { editor.timeline.titles.size == 1 }
        assertEquals(Title.styles["Editorial"], store.read().titles.first().format)
        click("Layers")
        ui.onNodeWithText("Black & white").assertIsSelected()
        click("Sepia")
        ui.onNodeWithText("Black & white").assertIsNotSelected()
        ui.onNodeWithText("Sepia").assertIsSelected()
        click("Apply")
        waitFor { editor.timeline.adjustments.size == 1 }
        assertEquals(85, store.read().adjustments.first().amount)
        ui.waitUntil(60_000) { ui.runOnUiThread { editor.player?.playbackState == Player.STATE_READY } }
        val lastFrame = editor.timeline.duration - 1
        ui.runOnUiThread { editor.seek(0) }
        ui.onNodeWithContentDescription("Play").performClick()
        ui.waitUntil(30_000) { editor.frame == lastFrame }
        assertEquals(editor.timeline, store.read())
    }
}
