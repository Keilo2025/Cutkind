// SPDX-License-Identifier: GPL-3.0-or-later
package org.cutkind.editor

import android.app.Application
import android.graphics.Bitmap
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.MenuDefaults
import androidx.compose.material3.Surface
import androidx.compose.ui.graphics.luminance
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onRoot
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.test.longClick
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.swipe
import androidx.compose.ui.geometry.Offset
import androidx.media3.common.Player
import androidx.test.platform.app.InstrumentationRegistry
import java.io.File
import java.util.UUID
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test

class WorkspaceTest {
    @get:Rule val ui = createComposeRule()

    @Test fun dragVolumeWithoutScrubbing() {
        val app = InstrumentationRegistry.getInstrumentation().targetContext.applicationContext as Application
        val store = ProjectStore(app, File(app.cacheDir, UUID.randomUUID().toString()))
        val assets = InstrumentationRegistry.getInstrumentation().context.assets
        val sound = Sound(fadeIn = 5, fadeOut = 4)
        val project = if ("volume-source.mp4" in assets.list("").orEmpty()) {
            val file = File(store.media, "${UUID.randomUUID()}.mp4")
            assets.open("volume-source.mp4").use { input -> file.outputStream().use { input.copyTo(it) } }
            val clip = Clip(Source(file.name, "Test tone", Kind.VIDEO, us(60), true), 1, 0, sound = sound)
            Timeline(clips = listOf(clip)).extractAudio(clip.id)
        } else {
            val sample = store.sample().first()
            val audio = Clip(testSignal(store.media), 0, 0, sound = sound)
            Timeline(clips = listOf(Clip(sample, 1, 0, frames = audio.frames), audio)).checked()
        }
        val audio = project.onTrack(0).single()
        store.save(project)
        lateinit var editor: Editor
        ui.runOnUiThread { editor = Editor(app, store) }
        ui.setContent { MaterialTheme { Cutkind(editor) } }
        ui.waitUntil(30_000) { editor.busy == null && editor.timeline.clips.size == 2 }
        val line = ui.onNodeWithContentDescription("Volume of Test tone")
        line.performScrollTo()
        line.performTouchInput {
            val start = Offset(center.x, height * 0.78f)
            swipe(start, start - Offset(0f, height * 3.5f))
        }
        ui.waitUntil(15_000) { editor.busy == null && editor.clip?.sound?.volume == 400 }
        assertEquals(0, editor.frame)
        assertEquals(project.replace(audio.copy(sound = audio.sound.copy(volume = 400))), store.read())
        ui.onNodeWithContentDescription("Undo").performClick()
        ui.waitUntil(15_000) { editor.busy == null && editor.timeline == project }
        assertEquals(project, store.read())
        line.performTouchInput { swipe(center, center + Offset(width * 0.3f, 0f)) }
        ui.waitUntil(5_000) { editor.frame > 30 }
        assertEquals(project, editor.timeline)
    }

    @Test fun longPressTargetsClip() {
        val app = InstrumentationRegistry.getInstrumentation().targetContext.applicationContext as Application
        val store = ProjectStore(app, File(app.cacheDir, UUID.randomUUID().toString()))
        val project = Timeline().add(store.sample())
        store.save(project)
        lateinit var editor: Editor
        ui.runOnUiThread { editor = Editor(app, store) }
        ui.setContent {
            MaterialTheme(colorScheme = CutkindColors) {
                // All workspace dropdowns use these Material defaults.
                val bg = MenuDefaults.containerColor.luminance()
                val rows = MenuDefaults.itemColors()
                for (color in listOf(rows.textColor, rows.leadingIconColor, rows.trailingIconColor)) {
                    val ink = color.luminance()
                    val ratio = (maxOf(ink, bg) + 0.05f) / (minOf(ink, bg) + 0.05f)
                    assertTrue("Low menu contrast for $color ($ratio)", ratio >= 4.5f)
                }
                Surface(color = Ink) { Cutkind(editor) }
            }
        }
        ui.waitUntil(30_000) { editor.busy == null && editor.timeline.clips.size == 2 }
        fun choose(label: String) {
            val action = ui.onNodeWithText(label).assertExists()
            // Inspect the full popup window on isolated emulators with -e menuShots true.
            if (InstrumentationRegistry.getArguments().getString("menuShots") == "true") {
                val automation = InstrumentationRegistry.getInstrumentation().uiAutomation
                automation.waitForIdle(500, 10_000)
                val image = automation.takeScreenshot()
                try {
                    File(app.cacheDir, "menu-${label.substringBefore(' ')}.png").outputStream().use {
                        check(image.compress(Bitmap.CompressFormat.PNG, 100, it))
                    }
                } finally {
                    image.recycle()
                }
            }
            action.performClick()
        }
        // The label is left-aligned. Its center can be fewer than 15 frames
        // from the cut. The two sample scenes have equal width.
        val night = ui.onNodeWithText("Night").fetchSemanticsNode().boundsInRoot
        val dusk = ui.onAllNodesWithText("Dusk").fetchSemanticsNodes()
            .single { it.boundsInRoot.center.y == night.center.y }.boundsInRoot
        val halfScene = (night.left - dusk.left) / 2f
        ui.onRoot().performTouchInput {
            longClick(Offset(night.left + halfScene, night.center.y))
        }
        choose("Split track here")
        ui.waitUntil(15_000) { editor.timeline.clips.size == 3 }
        assertEquals(project.clips.first(), editor.timeline.onTrack(1).first())
        ui.onRoot().performTouchInput { longClick(Offset(dusk.left + halfScene, dusk.center.y)) }
        choose("Transition to next clip")
        choose("Dip to black")
        ui.waitUntil(15_000) { editor.timeline.duration == 165 }
        assertEquals(Join("black", 15), store.read().onTrack(1)[1].incoming)
    }

    @Test fun samplePreviewSplitUndoAndRecovery() {
        val app = InstrumentationRegistry.getInstrumentation().targetContext.applicationContext as Application
        val root = File(app.cacheDir, UUID.randomUUID().toString())
        val store = ProjectStore(app, root)
        lateinit var editor: Editor
        ui.runOnUiThread { editor = Editor(app, store) }
        ui.setContent { MaterialTheme { Cutkind(editor) } }
        ui.waitUntil(30_000) { editor.busy == null }
        ui.onNodeWithText("Try a sample edit").performClick()
        ui.waitUntil(30_000) { editor.timeline.duration == 180 && editor.busy == null }
        ui.waitUntil(60_000) { ui.runOnUiThread { editor.player?.playbackState == Player.STATE_READY } }
        ui.onNodeWithContentDescription("Play").performClick()
        ui.waitUntil(30_000) { editor.frame >= 2 }
        ui.runOnUiThread { editor.seek(45, editor.timeline.clips.first().id) }
        ui.onNodeWithText("Split").performClick()
        ui.waitUntil(15_000) { editor.timeline.clips.size == 3 }
        assertEquals(45, store.read().clips.last().start)
        ui.onNodeWithContentDescription("Undo").performClick()
        ui.waitUntil(15_000) { editor.timeline.clips.size == 2 }
        ui.onNodeWithContentDescription("Redo").performClick()
        ui.waitUntil(15_000) { editor.timeline.clips.size == 3 }
        assertEquals(editor.timeline, store.read())
    }
}
