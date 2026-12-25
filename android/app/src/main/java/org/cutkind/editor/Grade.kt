// SPDX-License-Identifier: GPL-3.0-or-later
package org.cutkind.editor

import java.io.InputStream
import java.util.Base64
import kotlin.math.abs
import kotlin.math.pow
import kotlin.math.roundToInt
import kotlin.math.sqrt
import kotlinx.serialization.Serializable

@Serializable
data class ColorCube(val name: String, val size: Int, val rgb: String) {
    fun valid() = size in 2..65 && name.length in 1..255 && rgb.length == size * size * size * 4 &&
        rgb.all { it in 'a'..'z' || it in 'A'..'Z' || it in '0'..'9' || it == '+' || it == '/' }

    fun samples(): ByteArray = Base64.getDecoder().decode(rgb)

    companion object {
        private const val LIMIT = 16 * 1024 * 1024
        private const val ERROR = "Choose a valid 2–65 point 3D .cube with a 0–1 domain, up to 16 MB."

        fun parse(stream: InputStream, name: String): ColorCube {
            val data = java.io.ByteArrayOutputStream()
            val buffer = ByteArray(8192)
            while (true) {
                val count = stream.read(buffer)
                if (count < 0) break
                require(data.size() + count <= LIMIT) { ERROR }
                data.write(buffer, 0, count)
            }
            val spaces = Regex("\\s+")
            var n = 0
            var bytes = ByteArray(0)
            var index = 0
            for (line in data.toString("UTF-8").lineSequence()) {
                val row = line.substringBefore('#').trim()
                if (row.isEmpty()) continue
                val parts = row.split(spaces, limit = 5)
                when (parts.first()) {
                    "TITLE" -> continue
                    "LUT_3D_SIZE" -> {
                        require(n == 0 && parts.size == 2) { ERROR }
                        n = parts[1].toIntOrNull() ?: 0
                        require(n in 2..65) { ERROR }
                        bytes = ByteArray(n*n*n*3)
                    }
                    "DOMAIN_MIN", "DOMAIN_MAX" -> {
                        val expected = if (parts.first() == "DOMAIN_MIN") 0.0 else 1.0
                        require(parts.size == 4 && parts.drop(1).all { it.toDoubleOrNull() == expected }) { ERROR }
                    }
                    else -> {
                        require(parts.size == 3 && index < bytes.size) { ERROR }
                        for (word in parts) {
                            val v = word.toDoubleOrNull()
                            require(v != null && v.isFinite()) { ERROR }
                            bytes[index++] = (v.coerceIn(0.0, 1.0) * 255).roundToInt().toByte()
                        }
                    }
                }
            }
            require(n != 0 && index == bytes.size && name.length in 1..255) { ERROR }
            return ColorCube(name, n, Base64.getEncoder().encodeToString(bytes))
        }
    }
}

@Serializable
data class Grade(
    val ev: Int = 0, val temperature: Int = 0, val tint: Int = 0, val intensity: Int = 100,
    val target: Int = 0, val mask: Int = 0, val centerX: Int = 50, val centerY: Int = 50,
    val width: Int = 50, val height: Int = 50, val feather: Int = 20, val invert: Boolean = false,
    val lut: ColorCube? = null
) {
    fun valid() = ev in -30..30 && temperature in -100..100 && tint in -100..100 &&
        target in 0..3 && mask in 0..2 && width in 1..100 && height in 1..100 &&
        centerX in 0..100 && centerY in 0..100 && feather in 0..100 && intensity in 0..100 &&
        lut?.valid() != false

    fun gain(): FloatArray {
        val e = 2f.pow(ev / 22f)
        return floatArrayOf(e * (1 + temperature * .004f + tint * .002f), e * (1 - tint * .003f),
            e * (1 - temperature * .004f + tint * .002f))
    }

    // CPU reference for the small, isolated inspector frame. Movie uses the GPU.
    fun apply(pixels: IntArray, w: Int, h: Int) {
        val gain = gain()
        val bytes = lut?.samples()
        val n = lut?.size ?: 0
        val rgb = FloatArray(3)
        val f = FloatArray(3)
        for (i in pixels.indices) {
            val original = pixels[i]
            var weight = 1f
            if (mask != 0) {
                val dx = abs(((i % w + .5f) * 100 / w - centerX) * 2 / width)
                val dy = abs(((i / w + .5f) * 100 / h - centerY) * 2 / height)
                val d = if (mask == 1) sqrt(dx*dx + dy*dy) else maxOf(dx, dy)
                weight = if (feather == 0) { if (d <= 1) 1f else 0f }
                    else ((1 - d) * 100 / feather).coerceIn(0f, 1f)
                if (invert) weight = 1 - weight
            }
            if (weight <= 0f) continue
            fun channel(c: Int) = original ushr (16 - 8*c) and 255
            val t = (.2126f * channel(0) + .7152f * channel(1) + .0722f * channel(2)) / 127.5f - 1
            weight *= when (target) {
                1 -> maxOf(0f, -t)
                2 -> 1 - abs(t)
                3 -> maxOf(0f, t)
                else -> 1f
            }
            for (c in 0..2) rgb[c] = minOf(255f, channel(c) * gain[c])
            if (bytes != null && intensity > 0) {
                var base = 0
                for (c in 2 downTo 0) {
                    val v = rgb[c] * (n - 1) / 255
                    val k = minOf(n - 2, v.toInt())
                    base = base * n + k
                    f[c] = v - k
                }
                for (c in 0..2) {
                    fun plane(z: Int): Float {
                        fun row(y: Int): Float {
                            val j = (base + n * (y + z * n)) * 3 + c
                            val a = bytes[j].toInt() and 255
                            val b = bytes[j+3].toInt() and 255
                            return a + (b - a) * f[0]
                        }
                        return row(0) * (1-f[1]) + row(1) * f[1]
                    }
                    rgb[c] += (plane(0) * (1-f[2]) + plane(1) * f[2] - rgb[c]) * intensity / 100f
                }
            }
            var result = original and -0x1000000
            for (c in 0..2) {
                val v = (channel(c) + (rgb[c] - channel(c)) * weight).roundToInt()
                result = result or (v shl (16 - 8*c))
            }
            pixels[i] = result
        }
    }
}
