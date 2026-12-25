// SPDX-License-Identifier: GPL-3.0-or-later
package org.cutkind.editor

import android.content.Context
import android.graphics.Bitmap
import android.opengl.GLES20
import androidx.annotation.OptIn
import androidx.media3.common.VideoFrameProcessingException
import androidx.media3.common.util.GlProgram
import androidx.media3.common.util.GlUtil
import androidx.media3.common.util.Size
import androidx.media3.common.util.UnstableApi
import androidx.media3.effect.BaseGlShaderProgram
import androidx.media3.effect.GlEffect
import kotlin.math.ceil
import kotlin.math.sqrt

@OptIn(UnstableApi::class)
internal class GradeEffect(private val grade: Grade) : GlEffect {
    override fun toGlShaderProgram(context: Context, useHdr: Boolean): BaseGlShaderProgram = try {
        GradeProgram(grade, useHdr)
    } catch (e: GlUtil.GlException) {
        throw VideoFrameProcessingException(e)
    }
}

// Tile blue slices into a square atlas. Bilinear sampling within each slice,
// followed by a blue-axis blend, gives trilinear interpolation on GLES 2.
@OptIn(UnstableApi::class)
private class GradeProgram(g: Grade, hdr: Boolean) : BaseGlShaderProgram(hdr, 1) {
    private val program = GlProgram(VERTEX, FRAGMENT)
    private val texture: Int

    init {
        val n = g.lut?.size ?: 1
        val tiles = ceil(sqrt(n.toDouble())).toInt()
        val side = tiles * n
        val pixels = IntArray(side * side)
        g.lut?.samples()?.let { bytes ->
            for (z in 0 until n) for (y in 0 until n) for (x in 0 until n) {
                val i = (x + n*(y + n*z)) * 3
                val p = x + z % tiles * n + (y + z / tiles * n) * side
                pixels[p] = android.graphics.Color.rgb(bytes[i].toInt() and 255,
                    bytes[i+1].toInt() and 255, bytes[i+2].toInt() and 255)
            }
        }
        val atlas = Bitmap.createBitmap(pixels, side, side, Bitmap.Config.ARGB_8888)
        texture = try { GlUtil.createTexture(atlas) } finally { atlas.recycle() }
        program.setBufferAttribute("position", GlUtil.getNormalizedCoordinateBounds(), 4)
        program.setFloatsUniform("gain", g.gain())
        program.setFloatsUniform("region", floatArrayOf(g.centerX / 100f, g.centerY / 100f, g.width / 200f, g.height / 200f))
        program.setFloatsUniform("mode", floatArrayOf(g.target.toFloat(), g.mask.toFloat(), g.feather / 100f, if (g.invert) 1f else 0f))
        program.setFloatsUniform("cube", floatArrayOf(n.toFloat(), tiles.toFloat(), if (n == 1) 0f else g.intensity / 100f))
        program.setSamplerTexIdUniform("atlas", texture, 1)
    }

    override fun configure(inputWidth: Int, inputHeight: Int) = Size(inputWidth, inputHeight)

    override fun drawFrame(inputTexId: Int, presentationTimeUs: Long) {
        try {
            program.use()
            program.setSamplerTexIdUniform("picture", inputTexId, 0)
            program.bindAttributesAndUniforms()
            GLES20.glDrawArrays(GLES20.GL_TRIANGLE_STRIP, 0, 4)
            GlUtil.checkGlError()
        } catch (e: GlUtil.GlException) {
            throw VideoFrameProcessingException(e, presentationTimeUs)
        }
    }

    override fun release() {
        try {
            program.delete()
            GlUtil.deleteTexture(texture)
        } catch (e: GlUtil.GlException) {
            throw VideoFrameProcessingException(e)
        } finally { super.release() }
    }
}

private const val VERTEX = """
attribute vec4 position;
varying vec2 uv;
void main() {
    gl_Position = position;
    uv = position.xy * 0.5 + 0.5;
}
"""

private const val FRAGMENT = """
precision highp float;
varying vec2 uv;
uniform sampler2D picture;
uniform sampler2D atlas;
uniform vec3 gain;
uniform vec4 region;
uniform vec4 mode;
uniform vec3 cube;
vec3 slice(vec2 rg, float blue) {
    vec2 origin = vec2(mod(blue, cube.y), floor(blue / cube.y)) * cube.x;
    return texture2D(atlas, (origin + rg + 0.5) / (cube.x * cube.y)).rgb;
}
void main() {
    vec4 src = texture2D(picture, uv);
    vec3 rgb = clamp(src.rgb * gain, 0.0, 1.0);
    if (cube.z > 0.0) {
        vec3 p = rgb * (cube.x - 1.0);
        vec3 mapped = mix(slice(p.rg, floor(p.b)), slice(p.rg, ceil(p.b)), fract(p.b));
        rgb = mix(rgb, mapped, cube.z);
    }
    float w = 1.0;
    if (mode.y > 0.0) {
        vec2 d = abs(vec2(uv.x, 1.0 - uv.y) - region.xy) / region.zw;
        float dist = mode.y == 1.0 ? length(d) : max(d.x, d.y);
        w = mode.z > 0.0 ? clamp((1.0 - dist) / mode.z, 0.0, 1.0) : step(dist, 1.0);
        if (mode.w > 0.0) w = 1.0 - w;
    }
    float t = 2.0 * dot(src.rgb, vec3(0.2126, 0.7152, 0.0722)) - 1.0;
    if (mode.x == 1.0) w *= max(0.0, -t);
    if (mode.x == 2.0) w *= 1.0 - abs(t);
    if (mode.x == 3.0) w *= max(0.0, t);
    gl_FragColor = vec4(mix(src.rgb, rgb, w), src.a);
}
"""
