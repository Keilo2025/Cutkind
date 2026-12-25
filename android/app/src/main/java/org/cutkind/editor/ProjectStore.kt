// SPDX-License-Identifier: GPL-3.0-or-later
package org.cutkind.editor

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.LinearGradient
import android.graphics.Paint
import android.graphics.Shader
import android.media.MediaMetadataRetriever
import android.net.Uri
import android.provider.OpenableColumns
import android.util.AtomicFile
import java.io.DataInputStream
import java.io.DataOutputStream
import java.io.File
import java.io.InputStream
import java.io.OutputStream
import java.util.UUID
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json

private const val MAGIC = "CutkindAndroid1"
private const val MAX_MANIFEST = 8 * 1024 * 1024

class ProjectStore(private val context: Context, root: File = context.filesDir) {
    val media = File(root, "media").apply { mkdirs() }
    private val draft = AtomicFile(File(root, "draft.json"))
    private val resolver = context.contentResolver

    fun read(): Timeline {
        if (!draft.baseFile.exists() && !File(draft.baseFile.path + ".bak").exists()) return Timeline()
        val restored = Json.decodeFromString<Timeline>(draft.readFully().decodeToString()).checked()
        require(restored.files.all { File(media, it).isFile }) { "A video is missing from this draft." }
        return restored
    }

    fun save(timeline: Timeline) {
        val bytes = encode(timeline)
        val output = draft.startWrite()
        try {
            output.write(bytes)
            draft.finishWrite(output)
        } catch (e: Exception) {
            draft.failWrite(output)
            throw e
        }
    }

    fun collect(keeping: Set<String>) {
        media.listFiles()?.filter { it.name !in keeping }?.forEach { it.delete() }
    }

    private fun encode(timeline: Timeline): ByteArray {
        val bytes = Json.encodeToString(timeline.checked()).encodeToByteArray()
        require(bytes.size <= MAX_MANIFEST) { "Project is too large." }
        return bytes
    }

    private fun newFile(ext: String) = File(media, "${UUID.randomUUID()}.$ext")

    fun import(uri: Uri): Source {
        val name = resolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use {
            if (it.moveToFirst()) it.getString(0) else null
        }?.take(256) ?: "Media"
        val ext = when (val type = resolver.getType(uri).orEmpty()) {
            "image/png" -> "png"
            "image/webp" -> "webp"
            "image/jpeg" -> "jpg"
            else -> when {
                type.startsWith("image/") -> error("Choose a JPEG, PNG or WebP image.")
                type.startsWith("audio/") -> "m4a"
                else -> "mp4"
            }
        }
        val file = newFile(ext)
        try {
            checkNotNull(resolver.openInputStream(uri)).use { input ->
                file.outputStream().use { input.copyTo(it, 128 * 1024) }
            }
            return inspect(file, name)
        } catch (e: Exception) {
            file.delete()
            throw e
        }
    }

    private fun inspect(file: File, name: String): Source {
        if (file.extension in listOf("png", "jpg", "webp")) {
            val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
            BitmapFactory.decodeFile(file.path, bounds)
            require(bounds.outWidth > 0 && bounds.outHeight > 0) { "Cannot read this image." }
            return Source(file.name, name, Kind.IMAGE, us(3 * FPS), false)
        }
        val info = MediaMetadataRetriever()
        try {
            info.setDataSource(file.path)
            val audio = info.extractMetadata(MediaMetadataRetriever.METADATA_KEY_HAS_AUDIO) == "yes"
            val video = info.extractMetadata(MediaMetadataRetriever.METADATA_KEY_HAS_VIDEO) == "yes"
            val ms = info.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toLongOrNull() ?: 0
            require((audio || video) && ms in 34..43_200_000) { "Choose a playable clip of up to 12 hours." }
            return Source(file.name, name, if (video) Kind.VIDEO else Kind.AUDIO, ms * 1000, audio)
        } finally {
            info.release()
        }
    }

    fun sample(): List<Source> = listOf("Dusk", "Night").mapIndexed { scene, name ->
        val image = Bitmap.createBitmap(1280, 720, Bitmap.Config.ARGB_8888)
        val file = newFile("png")
        try {
            val canvas = Canvas(image)
            val paint = Paint(Paint.ANTI_ALIAS_FLAG)
            paint.shader = LinearGradient(0f, 0f, 0f, 680f,
                if (scene == 0) 0xff7553a6.toInt() else 0xff152445.toInt(),
                if (scene == 0) 0xffffad90.toInt() else 0xff54b6bf.toInt(), Shader.TileMode.CLAMP)
            canvas.drawPaint(paint)
            paint.shader = null
            paint.color = if (scene == 0) 0xffffdcad.toInt() else 0xffddfff9.toInt()
            canvas.drawCircle(620f + 60f * scene, 295f - 100f * scene, 98f - 30f * scene, paint)
            for (i in 0..5) {
                paint.color = (if (scene == 0) 0xff705080 else 0xff365181).toInt() - i * 0x080910
                val x = if ((i + scene) % 2 == 0) 190f else 1060f
                canvas.drawOval(x - 750, 330f + i * 60f, x + 750, 1200f, paint)
            }
            file.outputStream().use { check(image.compress(Bitmap.CompressFormat.PNG, 100, it)) }
            inspect(file, name)
        } finally {
            image.recycle()
        }
    }

    // Length-prefixed streams keep memory bounded. Archive filenames never become filesystem paths.
    fun pack(timeline: Timeline, stream: OutputStream) {
        val json = encode(timeline)
        val out = DataOutputStream(stream.buffered())
        out.writeUTF(MAGIC)
        out.writeInt(json.size)
        out.write(json)
        for (id in timeline.files) {
            val file = File(media, id)
            val size = file.length()
            require(size > 0)
            out.writeLong(size)
            file.inputStream().use { check(it.copyTo(out, 128 * 1024) == size) }
        }
        out.flush()
    }

    fun unpack(stream: InputStream): Timeline {
        val input = DataInputStream(stream.buffered())
        require(input.readUTF() == MAGIC) { "Choose a Cutkind Android project." }
        val length = input.readInt()
        require(length in 1..MAX_MANIFEST)
        val bytes = ByteArray(length).also(input::readFully)
        val timeline = Json.decodeFromString<Timeline>(bytes.decodeToString()).checked()
        val copies = mutableMapOf<String, File>()
        val buffer = ByteArray(128 * 1024)
        try {
            for (id in timeline.files) {
                val file = newFile(id.substringAfterLast('.'))
                copies[id] = file
                var remaining = input.readLong()
                require(remaining in 1..media.usableSpace) { "Invalid file size or insufficient storage." }
                file.outputStream().use { output ->
                    while (remaining > 0) {
                        val count = minOf(buffer.size.toLong(), remaining).toInt()
                        input.readFully(buffer, 0, count)
                        output.write(buffer, 0, count)
                        remaining -= count
                    }
                }
                val expected = timeline.clips.first { it.source.file == id }.source
                require(inspect(file, expected.name) == expected.copy(file = file.name)) {
                    "Project media does not match its timeline."
                }
            }
            require(input.read() == -1)
            return timeline.copy(clips = timeline.clips.map {
                it.copy(source = it.source.copy(file = copies.getValue(it.source.file).name))
            }).checked()
        } catch (e: Exception) {
            copies.values.forEach { it.delete() }
            throw e
        }
    }
}
