// SPDX-License-Identifier: GPL-3.0-or-later
package org.cutkind.editor

import android.content.Context
import androidx.annotation.OptIn
import androidx.media3.common.GlObjectsProvider
import androidx.media3.common.GlTextureInfo
import androidx.media3.common.util.UnstableApi
import androidx.media3.effect.GlEffect
import androidx.media3.effect.GlShaderProgram
import androidx.media3.effect.PassthroughShaderProgram
import kotlin.math.ceil

// Media3's setFrameRate only limits the maximum rate. Sample the retimed picture on the
// project grid before applying timed overlays, including repeated frames in slow motion.
@OptIn(UnstableApi::class)
internal class FrameGrid(spans: List<Span>, private val duration: Int) : GlEffect {
    private val intervals = spans.flatMap { span ->
        if (span.clip == null) listOf(Motion(0, span.frames, span.start, span.start + span.frames))
        else span.motionGroups().flatten()
    }

    override fun toGlShaderProgram(context: Context, useHdr: Boolean): GlShaderProgram = GridProgram()

    private inner class GridProgram : PassthroughShaderProgram() {
        private var next = -1
        private var references = 0

        override fun queueInputFrame(provider: GlObjectsProvider, input: GlTextureInfo, presentationTimeUs: Long) {
            val position = presentationTimeUs * FPS / 1_000_000.0
            val frame = (position + .002).toInt()
            val index = intervals.binarySearchBy(frame) { it.start }
            val part = intervals[if (index >= 0) index else maxOf(0, -index - 2)]
            val step = if (part.count == 0) 1.0 else part.frames.toDouble() / part.count
            val end = minOf(duration, part.end, ceil(position + step - .002).toInt())
            // A seek can begin in the middle of the composition.
            if (next < 0 || frame - next > FPS || next - frame > FPS) next = frame.coerceAtLeast(0)
            if (next >= end) {
                inputListener.onInputFrameProcessed(input)
                inputListener.onReadyToAcceptInputFrame()
                return
            }
            // Keep a single texture alive until all its samples are consumed.
            references = end - next
            while (next < end) super.queueInputFrame(provider, input, us(next++))
        }

        override fun releaseOutputFrame(texture: GlTextureInfo) {
            if (references > 0 && --references == 0) super.releaseOutputFrame(texture)
        }

        override fun flush() {
            next = -1
            references = 0
            super.flush()
        }
    }
}
