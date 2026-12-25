// SPDX-License-Identifier: GPL-3.0-or-later
package org.cutkind.editor

import android.content.ActivityNotFoundException
import android.content.ContentValues
import android.content.ContextWrapper
import android.content.Intent
import android.net.Uri
import android.provider.MediaStore
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.core.content.IntentCompat
import androidx.test.platform.app.InstrumentationRegistry
import kotlinx.serialization.json.*
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import java.io.File
import java.util.UUID

class ExportSharingTest {
    @get:Rule val ui = createComposeRule()

    @Test fun servicePublishesBeforeOfferingShare() {
        val app = InstrumentationRegistry.getInstrumentation().targetContext
        val resolver = app.contentResolver
        val store = ProjectStore(app)
        val sources = store.sample()
        val timeline = Timeline(clips = listOf(Clip(sources.first(), 1, 0, frames = 15)))
        val created = mutableSetOf<Uri>()
        try {
            // Keep a foreground activity for the export service. Test both a library
            // insert and a pre-existing writable content URI like CreateDocument returns.
            ui.setContent { MaterialTheme { androidx.compose.material3.Text("Export test") } }
            val file = checkNotNull(resolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI,
                ContentValues().apply {
                    put(MediaStore.MediaColumns.DISPLAY_NAME, "test-${UUID.randomUUID()}.mp4")
                    put(MediaStore.MediaColumns.MIME_TYPE, "video/mp4")
                }))
            created.add(file)
            for (target in listOf(null, file)) {
                ui.runOnIdle {
                    ExportService.start(app, timeline, 360, target)
                    assertNull(ExportService.status.value.savedMovie)
                }
                ui.waitUntil(90_000) { !ExportService.status.value.running }
                val result = ExportService.status.value
                val actual = checkNotNull(result.savedMovie) { result.message }
                created.add(actual)
                if (target != null) assertEquals(target, actual)
                assertEquals("content", actual.scheme)
                checkNotNull(resolver.openInputStream(actual)).use { stream ->
                    assertEquals(8, stream.read(ByteArray(8)))
                }
                assertFalse(File(app.cacheDir, "render.mp4").exists())
            }
        } finally {
            if (ExportService.status.value.running) ExportService.cancel(app)
            else ExportService.status.value = ExportState()
            created.forEach { resolver.delete(it, null, null) }
            sources.forEach { File(store.media, it.file).delete() }
        }
    }

    @Test fun shareOnlyTheSavedMovie() {
        val instrumentation = InstrumentationRegistry.getInstrumentation()
        val fixture = instrumentation.context.assets.open("export-sharing.json").bufferedReader().use {
            Json.parseToJsonElement(it.readText()).jsonArray
        }
        val movie = Uri.parse("content://media/external/video/media/125")
        val requests = mutableListOf<Intent>()
        var missing = false
        var closed = false
        val context = object : ContextWrapper(instrumentation.targetContext) {
            override fun startActivity(intent: Intent) {
                if (missing && intent.action == Intent.ACTION_SEND) throw ActivityNotFoundException()
                requests.add(intent)
            }
        }
        ui.setContent {
            CompositionLocalProvider(LocalContext provides context) {
                MaterialTheme(colorScheme = CutkindColors) {
                    ExportShareSheet(movie, "Movie saved.") { closed = true }
                }
            }
        }
        ui.waitForIdle()
        assertTrue(requests.isEmpty())
        fun tap(label: String) = ui.onNodeWithText(label).performScrollTo().performClick()
        fun checkMovie(intent: Intent) {
            assertEquals(Intent.ACTION_SEND, intent.action)
            assertEquals("video/mp4", intent.type)
            assertEquals(movie, IntentCompat.getParcelableExtra(intent, Intent.EXTRA_STREAM, Uri::class.java))
            assertEquals(movie, intent.clipData!!.getItemAt(0).uri)
            assertEquals(Intent.FLAG_GRANT_READ_URI_PERMISSION, intent.flags)
        }
        assertEquals(fixture.size, ShareDestination.entries.size)
        fixture.forEachIndexed { index, value ->
            val name = value.jsonObject.getValue("name").jsonPrimitive.content
            val destination = ShareDestination.entries[index]
            assertEquals(name, destination.title)
            assertEquals(value.jsonObject.getValue("url").jsonPrimitive.content, destination.url)
            tap(name)
            checkMovie(requests.single())
            assertEquals(destination.packages.first(), requests.single().`package`)
            requests.clear()
        }
        tap("Share with another app")
        assertEquals(Intent.ACTION_CHOOSER, requests.single().action)
        val send = IntentCompat.getParcelableExtra(requests.single(), Intent.EXTRA_INTENT, Intent::class.java)!!
        checkMovie(send)
        assertNull(send.`package`)
        requests.clear()
        missing = true
        tap("TikTok")
        assertTrue(requests.isEmpty())
        tap("Open TikTok")
        assertEquals(Intent.ACTION_VIEW, requests.single().action)
        assertEquals(ShareDestination.TIKTOK.url, requests.single().dataString)
        assertNull(requests.single().clipData)
        tap("Done")
        ui.waitForIdle()
        assertTrue(closed)
    }
}
