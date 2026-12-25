// SPDX-License-Identifier: GPL-3.0-or-later
package org.cutkind.editor

import android.content.Context
import android.graphics.Bitmap
import android.graphics.Color
import android.graphics.Matrix
import androidx.media3.effect.BitmapOverlay
import androidx.media3.effect.StaticOverlaySettings
import android.media.MediaCodecList
import android.media.MediaFormat
import androidx.annotation.OptIn
import androidx.media3.common.C
import androidx.media3.common.MimeTypes
import androidx.media3.common.audio.AudioProcessor
import androidx.media3.common.audio.BaseAudioProcessor
import androidx.media3.common.util.Size
import androidx.media3.common.util.UnstableApi
import androidx.media3.effect.MatrixTransformation
import androidx.media3.effect.Presentation
import androidx.media3.effect.OverlayEffect
import androidx.media3.transformer.Composition
import androidx.media3.transformer.DefaultEncoderFactory
import androidx.media3.transformer.EditedMediaItemSequence
import androidx.media3.transformer.Effects
import androidx.media3.transformer.Transformer
import java.io.File
import java.nio.ByteBuffer
import kotlin.math.PI
import kotlin.math.roundToInt
import kotlin.math.sin

@OptIn(UnstableApi::class)
object Movie {
    // Transformer can encode in landscape and tag portrait rotation for narrower codecs.
    fun resolutions(timeline: Timeline): List<Int> {
        val encoders = MediaCodecList(MediaCodecList.REGULAR_CODECS).codecInfos.filter { it.isEncoder }
        if (timeline.audible().isNotEmpty() && encoders.none { MimeTypes.AUDIO_AAC in it.supportedTypes }) {
            return emptyList()
        }
        return listOf(360, 720, 1080, 2160).filter { height ->
            val width = height * 16 / 9
            encoders.any { codec ->
                runCatching {
                    val caps = codec.getCapabilitiesForType(MediaFormat.MIMETYPE_VIDEO_AVC)
                    caps.videoCapabilities?.areSizeAndRateSupported(width, height, FPS.toDouble()) == true &&
                        android.media.MediaCodecInfo.CodecCapabilities.COLOR_FormatSurface in caps.colorFormats
                }.getOrDefault(false)
            }
        }
    }

    fun transformer(context: Context, listener: Transformer.Listener): Transformer =
        Transformer.Builder(context)
            .setVideoMimeType(MimeTypes.VIDEO_H264)
            .setAudioMimeType(MimeTypes.AUDIO_AAC)
            .setEncoderFactory(DefaultEncoderFactory.Builder(context).setEnableFallback(false).build())
            .addListener(listener).build()

    fun build(timeline: Timeline, media: File, shortEdge: Int): Composition {
        require(timeline.checked().duration > 0)
        val longEdge = shortEdge * 16 / 9
        val width = if (timeline.vertical) shortEdge else longEdge
        val height = if (timeline.vertical) longEdge else shortEdge
        val sequences = mutableListOf<EditedMediaItemSequence>()
        val picture = EditedMediaItemSequence.Builder(setOf(C.TRACK_TYPE_VIDEO))
        val spans = timeline.picture()
        for (span in spans) {
            val clip = span.clip
            if (clip == null) picture.addGap(us(span.frames))
            else for (parts in span.motionGroups()) picture.addItem(clip.mediaItem(media, parts, false)
                .also { if (clip.timing == null || parts.first().count == 0) it.setFrameRate(FPS) }
                .setEffects(Effects(emptyList(), listOfNotNull(Framing(clip, width, height),
                    clip.grade?.let(::GradeEffect)))).build())
        }
        sequences += picture.build()
        val curves = timeline.mixer?.curves(timeline) { mixLevels(media, it) }
        for (lane in timeline.audible()) {
            val sound = EditedMediaItemSequence.Builder(setOf(C.TRACK_TYPE_AUDIO))
            var cursor = 0
            for (clip in lane) {
                if (cursor < clip.start) sound.addGap(us(clip.start - cursor))
                val span = Span(clip, clip.start, clip.frames)
                for (parts in span.motionGroups()) {
                    val first = parts.first()
                    if (first.count == 0) sound.addGap(us(first.frames))
                    else {
                        val processor = ClipAudio(clip, timeline.outgoing(clip), first.start - clip.start,
                            curves?.get(clip.id))
                        sound.addItem(clip.mediaItem(media, parts, true)
                            .setEffects(Effects(listOf(processor), emptyList())).build())
                    }
                }
                cursor = clip.end
            }
            if (cursor < timeline.duration) sound.addGap(us(timeline.duration - cursor))
            sequences += sound.build()
        }
        // Size generated black frames the same way as real pictures.
        val output = Presentation.createForWidthAndHeight(width, height, Presentation.LAYOUT_SCALE_TO_FIT)
        val effects = mutableListOf<androidx.media3.common.Effect>(output)
        if (spans.any { it.clip?.timing != null }) effects += FrameGrid(spans, timeline.duration)
        if (timeline.clips.any { !it.audioOnly && it.incoming != null }) {
            effects += OverlayEffect(listOf(DipOverlay(timeline, spans, width, height)))
        }
        effects += timeline.adjustments.map(::LayerMatrix)
        if (timeline.titles.isNotEmpty()) effects += OverlayEffect(listOf(TitleOverlay(timeline.titles, width, height)))
        if (timeline.graphics.isNotEmpty()) {
            effects += OverlayEffect(listOf(GraphicOverlay(timeline.graphics, width, height)))
        }
        val captions = timeline.captions
        if (captions.visible && captions.cues.isNotEmpty()) {
            effects += OverlayEffect(listOf(CaptionOverlay(captions, timeline.duration, width, height)))
        }
        return Composition.Builder(sequences)
            .setHdrMode(Composition.HDR_MODE_TONE_MAP_HDR_TO_SDR_USING_OPEN_GL)
            .setEffects(Effects(emptyList(), effects)).build()
    }

}

// Apply Fit/Fill, zoom and pan in one pass, before any pixels have been cropped.
@OptIn(UnstableApi::class)
private class Framing(val clip: Clip, val width: Int, val height: Int) : MatrixTransformation {
    private val matrix = Matrix()
    override fun configure(inputWidth: Int, inputHeight: Int): Size {
        val sx = width.toFloat() / inputWidth
        val sy = height.toFloat() / inputHeight
        val scale = (if (clip.fill) maxOf(sx, sy) else minOf(sx, sy)) * clip.zoom / 100
        matrix.setScale(scale / sx, scale / sy)
        matrix.postTranslate(clip.x / 50f, -clip.y / 50f)
        return Size(width, height)
    }
    override fun getMatrix(presentationTimeUs: Long) = matrix
}

@OptIn(UnstableApi::class)
private class DipOverlay(timeline: Timeline, private val spans: List<Span>, width: Int, height: Int) : BitmapOverlay() {
    private val bitmap = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
    private val outgoing = timeline.clips.filter { it.incoming != null }.associateBy { it.track to it.start + it.overlap }
    private var color = Color.TRANSPARENT

    // The midpoint changes source in picture(). Cover it with the same
    // 1 - abs(2t - 1) ramp as the desktop compositor, underneath captions.
    private fun dip(us: Long): Pair<Int, Float> {
        val frame = ((us * FPS + 500_000) / 1_000_000).toInt()
        val i = spans.binarySearchBy(frame) { it.start }
        val clip = spans.getOrNull(if (i >= 0) i else -i - 2)?.clip ?: return Color.BLACK to 0f
        val owner = if (frame < clip.start + clip.overlap) clip else outgoing[clip.track to clip.end]
        if (owner == null || frame < owner.start) return Color.BLACK to 0f
        val t = (frame - owner.start).toFloat() / (owner.overlap - 1)
        return (if (owner.incoming?.style == "white") Color.WHITE else Color.BLACK) to
            (1f - kotlin.math.abs(2f * t - 1f)).coerceIn(0f, 1f)
    }

    override fun getBitmap(presentationTimeUs: Long): Bitmap {
        val next = dip(presentationTimeUs).first
        if (next != color) { bitmap.eraseColor(next); color = next }
        return bitmap
    }

    override fun getOverlaySettings(presentationTimeUs: Long): StaticOverlaySettings =
        StaticOverlaySettings.Builder().setAlphaScale(dip(presentationTimeUs).second).build()
}

@OptIn(UnstableApi::class)
internal class ClipAudio(private val clip: Clip, private val outgoing: Join? = null,
                         private val offset: Int = 0, private val curve: FloatArray? = null) : BaseAudioProcessor() {
    private var sample = 0L
    private var cursor = 0
    private var delay = FloatArray(0)

    override fun onConfigure(inputAudioFormat: AudioProcessor.AudioFormat): AudioProcessor.AudioFormat {
        if (inputAudioFormat.encoding !in listOf(C.ENCODING_PCM_16BIT, C.ENCODING_PCM_FLOAT)) {
            throw AudioProcessor.UnhandledAudioFormatException(inputAudioFormat)
        }
        return inputAudioFormat
    }

    override fun onFlush(streamMetadata: AudioProcessor.StreamMetadata) {
        val rate = inputAudioFormat.sampleRate
        sample = streamMetadata.positionOffsetUs * rate / 1_000_000
        cursor = 0
        val ms = when (clip.sound.effect) {
            "echo" -> 280
            "slapback" -> 85
            "room" -> 38
            else -> 0
        }
        delay = FloatArray(rate * ms / 1000 * inputAudioFormat.channelCount)
    }

    override fun queueInput(inputBuffer: ByteBuffer) {
        val out = replaceOutputBuffer(inputBuffer.remaining())
        val floats = inputAudioFormat.encoding == C.ENCODING_PCM_FLOAT
        val sound = clip.sound
        val amount = sound.amount / 100f
        while (inputBuffer.hasRemaining()) {
            val time = sample++.toDouble() / inputAudioFormat.sampleRate
            val frame = offset + time * FPS
            var gain = sound.gain(frame, clip.frames)
            if (curve != null) {
                val f = frame.coerceIn(0.0, clip.frames.toDouble())
                val i = minOf(f.toInt(), clip.frames - 1)
                gain *= curve[i] + (curve[i + 1] - curve[i]) * (f - i)
            }
            clip.incoming?.let { gain *= it.gain(frame / it.frames) }
            outgoing?.let { gain *= it.gain((clip.frames - frame) / it.frames) }
            if (sound.effect == "tremolo") gain *= 1 - amount * (1 - sin(2 * PI * 5 * time)) / 2
            repeat(inputAudioFormat.channelCount) {
                var value = if (floats) inputBuffer.float else inputBuffer.short / 32768f
                if (delay.isNotEmpty()) {
                    val wet = delay[cursor] * amount
                    delay[cursor] = if (sound.effect == "slapback") value else value + wet * 0.55f
                    value += wet
                    cursor = (cursor + 1) % delay.size
                }
                val mixed = (value * gain).coerceIn(-1.0, 1.0)
                if (floats) out.putFloat(mixed.toFloat())
                else out.putShort((mixed * 32768).roundToInt().coerceIn(-32768, 32767).toShort())
            }
        }
        out.flip()
    }
}
