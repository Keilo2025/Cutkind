// SPDX-License-Identifier: GPL-3.0-or-later
package org.cutkind.editor

import android.media.AudioFormat
import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.sqrt

// Movie.build runs on an IO dispatcher. Keep only one level per frame and
// use decoder timestamps, including silence before the first audio packet.
internal fun mixLevels(media: File, clip: Clip): FloatArray {
    val spans = Span(clip, clip.start, clip.frames).motionGroups().flatten().filter { it.count > 0 }
    if (spans.isEmpty()) return FloatArray(clip.frames)
    val first = spans.first().source
    val end = spans.last().let { it.source + it.count }
    val energy = DoubleArray(end - first)
    val counts = IntArray(end - first)

    fun accumulate(data: ByteBuffer, presentation: Long, format: MediaFormat) {
        val rate = format.getInteger(MediaFormat.KEY_SAMPLE_RATE)
        val channels = format.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
        val encoding = format.getInteger(MediaFormat.KEY_PCM_ENCODING, AudioFormat.ENCODING_PCM_16BIT)
        val floats = encoding == AudioFormat.ENCODING_PCM_FLOAT
        require(floats || encoding == AudioFormat.ENCODING_PCM_16BIT) { "Unsupported PCM format for mixing." }
        data.order(ByteOrder.LITTLE_ENDIAN)
        var sample = Math.floorDiv(presentation * rate + 500000L, 1000000L)
        while (data.remaining() >= channels * (if (floats) 4 else 2)) {
            val frame = Math.floorDiv(sample++ * FPS, rate.toLong()).toInt() - first
            var sum = 0.0
            repeat(channels) {
                val v = if (floats) data.float else data.short / 32768f
                sum += v * v
            }
            if (frame in energy.indices) {
                energy[frame] += sum
                counts[frame] += channels
            }
        }
    }

    val reader = MediaExtractor()
    try {
        reader.setDataSource(File(media, clip.source.file).path)
        val index = (0 until reader.trackCount).firstOrNull {
            reader.getTrackFormat(it).getString(MediaFormat.KEY_MIME)?.startsWith("audio/") == true
        } ?: error("Could not find the audio track.")
        val format = reader.getTrackFormat(index)
        reader.selectTrack(index)
        if (first > 0) reader.seekTo(us(first), MediaExtractor.SEEK_TO_PREVIOUS_SYNC)
        val mime = checkNotNull(format.getString(MediaFormat.KEY_MIME))
        if (mime == "audio/raw") {
            val buffer = ByteBuffer.allocateDirect(maxOf(65536, format.getInteger(MediaFormat.KEY_MAX_INPUT_SIZE, 0)))
            while (reader.sampleTrackIndex >= 0 && reader.sampleTime < us(end)) {
                buffer.clear()
                val size = reader.readSampleData(buffer, 0)
                if (size < 0) break
                buffer.limit(size)
                accumulate(buffer, reader.sampleTime, format)
                if (!reader.advance()) break
            }
        } else {
            val codec = MediaCodec.createDecoderByType(mime)
            try {
                // AAC priming packets can have negative timestamps. Feed them to
                // the decoder, then discard only the PCM before the clip starts.
                val offsetUs = maxOf(0L, -reader.sampleTime)
                codec.configure(format, null, null, 0)
                codec.start()
                val info = MediaCodec.BufferInfo()
                var eos = false
                var idle = 0
                while (true) {
                    check(++idle < 500) { "Audio analysis timed out." }
                    val input = if (eos) -1 else codec.dequeueInputBuffer(5000)
                    if (input >= 0) {
                        val time = reader.sampleTime
                        val size = if (reader.sampleTrackIndex < 0 || time >= us(end)) -1
                            else reader.readSampleData(checkNotNull(codec.getInputBuffer(input)), 0)
                        eos = size < 0
                        codec.queueInputBuffer(input, 0, size.coerceAtLeast(0), offsetUs + if (eos) us(end) else time,
                            if (eos) MediaCodec.BUFFER_FLAG_END_OF_STREAM else 0)
                        if (!eos) reader.advance()
                        idle = 0
                    }
                    val output = codec.dequeueOutputBuffer(info, 5000)
                    if (output < 0) continue
                    if (info.size > 0) {
                        accumulate(checkNotNull(codec.getOutputBuffer(output)), info.presentationTimeUs - offsetUs,
                            codec.getOutputFormat(output))
                    }
                    codec.releaseOutputBuffer(output, false)
                    if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) break
                    idle = 0
                }
            } finally { codec.release() }
        }
    } finally { reader.release() }
    val result = FloatArray(clip.frames)
    for (part in spans) {
        for (frame in part.start until part.end) {
            val index = part.sourceAt(frame) - first
            result[frame - clip.start] = sqrt(energy[index] / maxOf(1, counts[index])).toFloat()
        }
    }
    return result
}
