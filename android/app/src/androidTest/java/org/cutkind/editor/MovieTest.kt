// SPDX-License-Identifier: GPL-3.0-or-later
package org.cutkind.editor

import android.media.MediaMetadataRetriever
import kotlinx.serialization.json.*
import androidx.annotation.OptIn
import androidx.media3.common.util.UnstableApi
import androidx.media3.transformer.Composition
import androidx.media3.transformer.ExportException
import androidx.media3.transformer.ExportResult
import androidx.media3.transformer.Transformer
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.UUID
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import kotlin.math.abs
import kotlin.math.sin
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
@OptIn(UnstableApi::class)
class MovieTest {
    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private val context = instrumentation.targetContext

    @Test fun recoveryArchiveAndInterruptedImport() {
        val root = File(context.cacheDir, UUID.randomUUID().toString())
        try {
            val store = ProjectStore(context, root)
            val project = Timeline().add(store.sample())
            val cut = project.split(project.clips.first().id, 45)
            store.save(cut)
            assertEquals(cut, ProjectStore(context, root).read())
            val bytes = ByteArrayOutputStream().also { store.pack(cut, it) }.toByteArray()
            val imported = store.unpack(ByteArrayInputStream(bytes))
            assertEquals(2, imported.files.size)
            assertEquals(3, imported.clips.size)
            assertTrue(imported.files.none { it in cut.files })
            assertEquals(180, imported.duration)
            val count = store.media.listFiles()!!.size
            assertTrue(runCatching { store.unpack(ByteArrayInputStream(bytes.copyOf(bytes.size - 5))) }.isFailure)
            assertEquals(count, store.media.listFiles()!!.size)
            assertEquals(cut, store.read())
        } finally {
            root.deleteRecursively()
        }
    }

    @Test fun renderTrimmedVideoWithGapsAndMixedAudio() {
        val root = File(context.cacheDir, UUID.randomUUID().toString())
        val store = ProjectStore(context, root)
        try {
            val pictures = Timeline(vertical = false).add(store.sample())
            val input = File(store.media, "${UUID.randomUUID()}.mp4")
            val audio = testSignal(store.media)
            val scene = pictures.clips.first().copy(frames = 60)
            val first = pictures.copy(clips = listOf(scene, Clip(audio, 0, 0)))
            render(first, store.media, input)
            require(input.length() > 1000)
            val source = Source(input.name, "Scene", Kind.VIDEO, 2_000_000, true)
            val edit = Timeline(clips = listOf(
                Clip(source, 1, 0, first = 15, frames = 45, fill = true, zoom = 120),
                Clip(pictures.clips.last().source, 2, 15, frames = 15),
                Clip(audio, 0, 15, frames = 45, sound = Sound(volume = 50, fadeOut = 15))
            )).checked()
            assertTrue(360 in Movie.resolutions(edit))
            val directory = InstrumentationRegistry.getArguments().getString("additionalTestOutputDir")
                ?.let { File(it) } ?: context.cacheDir
            val output = File(directory, "cutkind-proof.mp4")
            render(edit, store.media, output)
            val info = MediaMetadataRetriever()
            try {
                info.setDataSource(output.path)
                fun field(key: Int) = info.extractMetadata(key)
                assertEquals("yes", field(MediaMetadataRetriever.METADATA_KEY_HAS_AUDIO))
                val ms = field(MediaMetadataRetriever.METADATA_KEY_DURATION)!!.toInt()
                assertTrue("Unexpected movie length $ms ms", abs(ms - 2000) <= 75)
                val width = field(MediaMetadataRetriever.METADATA_KEY_VIDEO_WIDTH)!!.toInt()
                val height = field(MediaMetadataRetriever.METADATA_KEY_VIDEO_HEIGHT)!!.toInt()
                assertEquals(setOf(640, 360), setOf(width, height))
                fun pixel(us: Long): Int {
                    val bitmap = checkNotNull(info.getFrameAtTime(us, MediaMetadataRetriever.OPTION_CLOSEST))
                    return bitmap.getPixel(bitmap.width / 2, bitmap.height / 2).also { bitmap.recycle() }
                }
                val before = pixel(250_000)
                assertNotEquals(before, pixel(750_000))
                assertTrue(android.graphics.Color.red(before) > 30)
                assertTrue(android.graphics.Color.red(pixel(1_800_000)) < 20)
            } finally {
                info.release()
            }
        } finally {
            root.deleteRecursively()
        }
    }

    @Test fun renderBoostedVolume() {
        val root = File(context.cacheDir, UUID.randomUUID().toString())
        val store = ProjectStore(context, root)
        try {
            val assets = instrumentation.context.assets
            val shared = "volume-source.mp4" in assets.list("").orEmpty()
            val project = if (shared) {
                val file = File(store.media, "${UUID.randomUUID()}.mp4")
                assets.open("volume-source.mp4").use { input -> file.outputStream().use { input.copyTo(it) } }
                val clip = Clip(Source(file.name, "Signal", Kind.VIDEO, us(60), true), 1, 0)
                Timeline(clips = listOf(clip)).extractAudio(clip.id)
            } else {
                Timeline(clips = listOf(Clip(store.sample().first(), 1, 0, frames = 60),
                    Clip(testSignal(store.media), 0, 0))).checked()
            }
            val sound = project.onTrack(0).single()
            val boosted = project.replace(sound.copy(sound = Sound(volume = 400, fadeIn = 5, fadeOut = 4)))
            val directory = InstrumentationRegistry.getArguments().getString("additionalTestOutputDir")
                ?.let { File(it) } ?: context.cacheDir
            val output = File(directory, "volume.mp4")
            render(boosted, store.media, output, if (shared && 1080 in Movie.resolutions(boosted)) 1080 else 360)
            val result = Clip(Source(output.name, "Export", Kind.VIDEO, us(60), true), 1, 0)
            fun middle(levels: FloatArray) = levels.slice(15 until 45).average()
            val gain = middle(mixLevels(directory, result)) / middle(mixLevels(store.media, sound))
            assertEquals(4.0, gain, 0.12)
        } finally { root.deleteRecursively() }
    }

    @Test fun renderExtractedSoundAndDip() {
        val root = File(context.cacheDir, UUID.randomUUID().toString())
        val store = ProjectStore(context, root)
        try {
            val image = store.sample().first()
            val input = File(store.media, "${UUID.randomUUID()}.mp4")
            val first = Timeline(clips = listOf(Clip(image, 1, 0, frames = 60),
                Clip(testSignal(store.media), 0, 0, frames = 60)))
            render(first, store.media, input)
            val source = Source(input.name, "Scene", Kind.VIDEO, 2_000_000, true)
            val video = Clip(source, 1, 0)
            val cut = Timeline(clips = listOf(video)).extractAudio(video.id).split(video.id, 24)
            val joined = cut.transition(cut.clips.last(), Join("black", 15))
            val directory = InstrumentationRegistry.getArguments().getString("additionalTestOutputDir")
                ?.let { File(it) } ?: context.cacheDir
            val output = File(directory, "clip-menu.mp4")
            render(joined, store.media, output)
            val info = MediaMetadataRetriever()
            try {
                info.setDataSource(output.path)
                assertEquals("yes", info.extractMetadata(MediaMetadataRetriever.METADATA_KEY_HAS_AUDIO))
                val ms = info.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)!!.toInt()
                assertTrue(abs(ms - 2000) <= 75)
                for (frame in listOf(5, 16, 30)) {
                    val bitmap = checkNotNull(info.getFrameAtTime(us(frame), MediaMetadataRetriever.OPTION_CLOSEST))
                    val red = android.graphics.Color.red(bitmap.getPixel(bitmap.width / 2, bitmap.height / 2))
                    bitmap.recycle()
                    assertEquals("Red at frame $frame = $red", frame == 16, red < 30)
                }
            } finally { info.release() }
        } finally { root.deleteRecursively() }
    }

    @Test fun graphicPreviewAndExport() {
        val root = File(context.cacheDir, UUID.randomUUID().toString())
        val store = ProjectStore(context, root)
        try {
            val assets = instrumentation.context.assets
            val fixture = assets.open("graphics.json").bufferedReader().use {
                Json.parseToJsonElement(it.readText()).jsonObject
            }
            val graphics = Json.decodeFromJsonElement<List<Graphic>>(fixture.getValue("graphics"))
            val scene = store.sample().first()
            val source = if ("graphics-source.mp4" in assets.list("").orEmpty()) {
                val file = File(store.media, UUID.randomUUID().toString() + ".mp4")
                assets.open("graphics-source.mp4").use { input -> file.outputStream().use { input.copyTo(it) } }
                Source(file.name, "Scene", Kind.VIDEO, 1_000_000, false)
            } else scene
            val project = Timeline(clips = listOf(Clip(source, 1, 0, frames = 30)), graphics = graphics).revised()
            store.save(project)
            assertEquals(graphics, store.read().graphics)
            val bytes = ByteArrayOutputStream().also { store.pack(project, it) }.toByteArray()
            assertEquals(graphics, store.unpack(ByteArrayInputStream(bytes)).graphics)
            val directory = InstrumentationRegistry.getArguments().getString("additionalTestOutputDir")
                ?.let { File(it) } ?: root
            val output = File(directory, "graphics.mp4")
            render(project, store.media, output, if (1080 in Movie.resolutions(project)) 1080 else 360)
            val overlay = GraphicOverlay(graphics, 360, 640)
            val info = MediaMetadataRetriever()
            try {
                info.setDataSource(output.path)
                for (field in listOf("activeFrames", "emptyFrames")) {
                    for (f in fixture.getValue(field).jsonArray) {
                        val frame = f.jsonPrimitive.int
                        val image = checkNotNull(info.getScaledFrameAtTime(us(frame),
                            MediaMetadataRetriever.OPTION_CLOSEST, 360, 640))
                        for (bitmap in listOf(overlay.getBitmap(us(frame)), image)) {
                            var green = 0
                            for (y in bitmap.height / 2 until bitmap.height) for (x in 0 until bitmap.width) {
                                val c = bitmap.getPixel(x, y)
                                if (android.graphics.Color.green(c) > 150 && android.graphics.Color.red(c) < 110
                                    && android.graphics.Color.blue(c) < 120) green++
                            }
                            assertEquals("Frame $frame, green $green", field == "activeFrames", green > 35)
                        }
                        image.recycle()
                    }
                }
            } finally { info.release() }
        } finally { root.deleteRecursively() }
    }

    private fun mixerSource(store: ProjectStore, f: org.json.JSONObject): File {
        val video = File(store.media, "${UUID.randomUUID()}.mp4")
        // When provided, use the exact source from the Mac mixer proof.
        val assets = instrumentation.context.assets
        if (assets.list("")?.contains("mixer-source.mp4") == true) {
            assets.open("mixer-source.mp4").use { input -> video.outputStream().use { input.copyTo(it) } }
            return video
        }
        val frames = f.getInt("frames")
        val rate = f.getInt("sampleRate")
        val period = f.getInt("period")
        val active = f.getInt("speechStart") until f.getInt("speechEnd")
        val scene = store.sample().first()
        val file = File(store.media, "${UUID.randomUUID()}.m4a")
        val size = frames * 2 * rate / FPS * 2
        val pcm = ByteBuffer.allocate(size + 44).order(ByteOrder.LITTLE_ENDIAN)
        pcm.put("RIFF".toByteArray()).putInt(size + 36).put("WAVEfmt ".toByteArray())
        pcm.putInt(16).putShort(1).putShort(1).putInt(rate).putInt(rate * 2).putShort(2).putShort(16)
        pcm.put("data".toByteArray()).putInt(size)
        repeat(size / 2) {
            val frame = it * FPS / rate - frames
            val value = if (frame >= 0 && frame !in active) 0 else if (it % period < period / 2) 3277 else -3277
            pcm.putShort(value.toShort())
        }
        file.writeBytes(pcm.array())
        val raw = Source(file.name, "Calibration", Kind.AUDIO, us(frames * 2), true)
        render(Timeline(clips = listOf(Clip(scene, 1, 0, frames = frames),
            Clip(scene, 1, frames, frames = frames), Clip(raw, 0, 0))), store.media, video)
        return video
    }

    @Test fun mixerRender() {
        val root = File(context.cacheDir, UUID.randomUUID().toString())
        val store = ProjectStore(context, root)
        try {
            val data = instrumentation.context.assets.open("mixer.json").bufferedReader().use { it.readText() }
            val f = org.json.JSONObject(data)
            val mixer = kotlinx.serialization.json.Json.decodeFromString<Mixer>(f.getJSONObject("mixer").toString())
            val frames = f.getInt("frames")
            val video = mixerSource(store, f)
            val source = Source(video.name, "Signal", Kind.VIDEO, us(frames * 2), true)
            val bed = Clip(source, 0, 0, frames = frames, stream = Stream.SOUND)
            val speech = Clip(source, 1, 0, first = frames, frames = frames)
            val project = Timeline(clips = listOf(bed, speech)).withMixer(mixer)
            val gains = mixer.curves(project) { mixLevels(store.media, it) }.getValue(bed.id)
            assertEquals(.1125f, gains[30], .001f)
            assertEquals(.3f, gains[50], .001f)
            val directory = InstrumentationRegistry.getArguments().getString("additionalTestOutputDir")
                ?.let { File(it) } ?: context.cacheDir
            val output = File(directory, "mixer.mp4")
            render(project, store.media, output)
            val levels = mixLevels(directory, Clip(source.copy(file = output.name, durationUs = us(frames)), 1, 0))
            assertTrue("Expected audible music on frame 10, got ${levels[10]}", levels[10] > .02f)
            assertEquals(1.86f, levels[30] / levels[10], .25f)
            assertEquals(.48f, levels[50] / levels[10], .1f)
        } finally { root.deleteRecursively() }
    }

    @Test fun formattedCaptionsPreviewAndExport() {
        val root = File(context.cacheDir, UUID.randomUUID().toString())
        val store = ProjectStore(context, root)
        try {
            val data = instrumentation.context.assets.open("captions.json").bufferedReader().use { it.readText() }
            val track = kotlinx.serialization.json.Json.decodeFromString<CaptionTrack>(data)
            val source = store.sample().first()
            val project = Timeline(clips = listOf(Clip(source, 1, 0, frames = 30)), captions = track).checked()
            store.save(project)
            assertEquals(track, store.read().captions)
            val output = File(root, "captions.mp4")
            render(project, store.media, output)
            val overlay = CaptionOverlay(track, 30, 360, 640)
            val info = MediaMetadataRetriever()
            try {
                info.setDataSource(output.path)
                for (frame in listOf(4, 5, 14, 15, 24, 25)) {
                    val bitmap = checkNotNull(info.getFrameAtTime(us(frame), MediaMetadataRetriever.OPTION_CLOSEST))
                    for (image in listOf(overlay.getBitmap(us(frame)), bitmap)) {
                        var green = 0
                        var red = 0
                        for (y in 76 until 136) for (x in 24 until 150) {
                            val pixel = image.getPixel(x, y)
                            val r = android.graphics.Color.red(pixel)
                            val g = android.graphics.Color.green(pixel)
                            val b = android.graphics.Color.blue(pixel)
                            if (g > 150 && r < 110 && b < 120) green++
                            if (r > 190 && g < 65 && b < 65) red++
                        }
                        assertEquals("Green pixels at frame $frame = $green", frame in 5..24, green > 35)
                        assertTrue("Unexpected red background at frame $frame", red < 50)
                    }
                    bitmap.recycle()
                }
            } finally {
                info.release()
            }
        } finally {
            root.deleteRecursively()
        }
    }

    @Test fun renderRhythm() {
        val root = File(context.cacheDir, UUID.randomUUID().toString())
        val store = ProjectStore(context, root)
        try {
            val assets = instrumentation.context.assets
            val data = Json.parseToJsonElement(assets.open("rhythm.json").bufferedReader().use { it.readText() }).jsonObject
            fun value(key: String) = data.getValue(key).jsonPrimitive.int
            val input = File(store.media, "${UUID.randomUUID()}.mp4")
            val reference = "cutkind-rhythm-source.mp4" in assets.list("").orEmpty()
            if (reference) {
                assets.open("cutkind-rhythm-source.mp4").use { stream -> input.outputStream().use { stream.copyTo(it) } }
            } else {
                val picture = store.sample().first()
                render(Timeline(clips = listOf(Clip(picture, 1, 0, frames = 60),
                    Clip(testSignal(store.media), 0, 0, frames = 60))), store.media, input)
            }
            val clip = Clip(store.import(android.net.Uri.fromFile(input)), 1, 0, frames = value("sourceFrames"))
            val keys = Json.decodeFromJsonElement<List<SpeedKey>>(data.getValue("keys"))
            val freeze = Freeze(value("freezeAt"), value("freezeFrames"))
            val layer = data.getValue("adjustment").jsonObject
            val title = data.getValue("title").jsonObject
            val cue = data.getValue("caption").jsonObject
            fun JsonObject.num(key: String) = getValue(key).jsonPrimitive.int
            fun JsonObject.str(key: String) = getValue(key).jsonPrimitive.content
            val project = Timeline(clips = listOf(clip)).retime(clip, keys, freeze)
                .addBeats(value("origin"), value("bpm")).copy(
                    adjustments = listOf(Adjustment(layer.num("start"), layer.num("end"), layer.str("id"), layer.num("amount"))),
                    titles = listOf(Title(title.num("start"), title.num("end"), title.str("text"),
                        Title.styles.getValue(title.str("style")))),
                    captions = CaptionTrack(animation = cue.str("animation"), cues = listOf(CaptionCue(cue.num("start"),
                        cue.num("end") - cue.num("start"), cue.str("text"))))
                ).revised()
            store.save(project)
            assertEquals(project, store.read())
            val archive = ByteArrayOutputStream().also { store.pack(project, it) }.toByteArray()
            val restored = store.unpack(ByteArrayInputStream(archive))
            assertEquals(project.clips.first().timing, restored.clips.first().timing)
            assertEquals(project.titles, restored.titles)
            assertEquals(project.adjustments, restored.adjustments)
            assertEquals(project.markers, restored.markers)
            assertEquals(project.captions, restored.captions)
            val directory = InstrumentationRegistry.getArguments().getString("additionalTestOutputDir")
                ?.let { File(it) } ?: context.cacheDir
            val output = File(directory, "rhythm.mp4")
            val edge = if (reference && 1080 in Movie.resolutions(project)) 1080 else 360
            render(project, store.media, output, edge)
            val info = MediaMetadataRetriever()
            try {
                info.setDataSource(output.path)
                assertEquals("yes", info.extractMetadata(MediaMetadataRetriever.METADATA_KEY_HAS_AUDIO))
                assertEquals(value("duration"), info.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_FRAME_COUNT)!!.toInt())
                val ms = info.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)!!.toInt()
                assertTrue("Movie length $ms", abs(ms - us(project.duration) / 1000) <= 50)
                if (reference) for (frame in listOf(4, 12, 28, 44, 46)) {
                    val bitmap = checkNotNull(info.getFrameAtTime(us(frame), MediaMetadataRetriever.OPTION_CLOSEST))
                    val color = bitmap.getPixel(bitmap.width * 9 / 10, bitmap.height / 3)
                    bitmap.recycle()
                    val mono = frame in layer.num("start") until layer.num("end")
                    val rgb = listOf(android.graphics.Color.red(color), android.graphics.Color.green(color),
                        android.graphics.Color.blue(color))
                    val target = if (mono) listOf(54, 54, 54) else listOf(255, 0, 0)
                    assertTrue("Color at $frame is $rgb", rgb.zip(target).all { (a,b) -> abs(a - b) <= 20 })
                }
            } finally { info.release() }

            // setFrameRate alone cannot create the three repeats required per input frame.
            val sample = clip.copy(frames = 9)
            val slow = Timeline(clips = listOf(sample)).retime(sample, listOf(SpeedKey(0, 25)), null)
            val slowFile = File(directory, "rhythm-quarter.mp4")
            render(slow, store.media, slowFile)
            val probe = MediaMetadataRetriever()
            try {
                probe.setDataSource(slowFile.path)
                assertEquals("yes", probe.extractMetadata(MediaMetadataRetriever.METADATA_KEY_HAS_AUDIO))
                assertEquals(36, probe.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_FRAME_COUNT)!!.toInt())
            } finally { probe.release() }
        } finally { root.deleteRecursively() }
    }

    @Test fun gradedMovie() {
        val root = File(context.cacheDir, UUID.randomUUID().toString())
        val store = ProjectStore(context, root)
        try {
            val data = instrumentation.context.assets.open("grade.json").bufferedReader().use { it.readText() }
            val f = org.json.JSONObject(data)
            val lut = ColorCube.parse(f.getString("cube").byteInputStream(), "swap.cube")
            val g = kotlinx.serialization.json.Json.decodeFromString<Grade>(f.getJSONObject("grade").toString()).copy(lut = lut)
            val input = f.getJSONArray("input")
            val picture = android.graphics.Bitmap.createBitmap(360, 640, android.graphics.Bitmap.Config.ARGB_8888)
            picture.eraseColor(android.graphics.Color.rgb(input.getInt(0), input.getInt(1), input.getInt(2)))
            val png = File(store.media, "${UUID.randomUUID()}.png")
            png.outputStream().use { check(picture.compress(android.graphics.Bitmap.CompressFormat.PNG, 100, it)) }
            val frames = f.getInt("frames")
            val clip = Clip(Source(png.name, "Swatch", Kind.IMAGE, us(frames), false), 1, 0)
            val edit = Timeline(clips = listOf(clip)).replace(clip.copy(grade = g))
            store.save(edit)
            assertEquals(edit, store.read())
            val dir = InstrumentationRegistry.getArguments().getString("additionalTestOutputDir")?.let { File(it) } ?: root
            val output = File(dir, "graded.mp4")
            render(edit, store.media, output)
            val reader = MediaMetadataRetriever()
            try {
                reader.setDataSource(output.path)
                assertEquals("1000", reader.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION))
                val frame = checkNotNull(reader.getFrameAtTime(us(10), MediaMetadataRetriever.OPTION_CLOSEST))
                for (image in listOf(gradeSample(picture, g, true).first, frame)) {
                    for ((y, key) in listOf(3 to "inside", 7 to "outside")) {
                        val p = image.getPixel(image.width / 2, image.height * y / 10)
                        for (c in 0..2) {
                            val actual = p ushr (16 - 8 * c) and 255
                            val expected = f.getJSONArray(key).getInt(c)
                            assertTrue("$key channel $c was $actual, expected $expected",
                                abs(actual - expected) <= f.getInt("tolerance"))
                        }
                    }
                    image.recycle()
                }
            } finally { reader.release() }
            picture.recycle()
        } finally { root.deleteRecursively() }
    }

    private fun render(project: Timeline, media: File, file: File, edge: Int = 360) {
        file.delete()
        val done = CountDownLatch(1)
        var problem: Exception? = null
        lateinit var renderer: Transformer
        instrumentation.runOnMainSync {
            renderer = Movie.transformer(context, object : Transformer.Listener {
                override fun onCompleted(composition: Composition, exportResult: ExportResult) = done.countDown()
                override fun onError(composition: Composition, exportResult: ExportResult, exportException: ExportException) {
                    problem = exportException
                    done.countDown()
                }
            })
            renderer.start(Movie.build(project, media, edge), file.path)
        }
        if (!done.await(120, TimeUnit.SECONDS)) {
            instrumentation.runOnMainSync { renderer.cancel() }
            fail("Export timed out")
        }
        problem?.let { throw it }
    }
}

internal fun testSignal(media: File): Source {
    val file = File(media, "${UUID.randomUUID()}.m4a")
    val rate = 44100
    val size = rate * 4
    val data = ByteBuffer.allocate(size + 44).order(ByteOrder.LITTLE_ENDIAN)
    data.put("RIFF".toByteArray()).putInt(size + 36).put("WAVEfmt ".toByteArray())
    data.putInt(16).putShort(1).putShort(1).putInt(rate).putInt(rate * 2).putShort(2).putShort(16)
    data.put("data".toByteArray()).putInt(size)
    repeat(2 * rate) { data.putShort((sin(it * 2 * Math.PI * 500 / rate) * 4000).toInt().toShort()) }
    file.writeBytes(data.array())
    return Source(file.name, "Test tone", Kind.AUDIO, 2_000_000, true)
}
