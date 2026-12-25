// SPDX-License-Identifier: GPL-3.0-or-later
package org.cutkind.editor

import java.util.UUID
import kotlinx.serialization.Serializable

const val FPS = 30
const val LIMIT = 12 * 3600 * FPS
fun us(frames: Int) = (frames * 1_000_000L + FPS / 2) / FPS
fun timecode(frame: Int) = "%02d:%02d:%02d".format(
    java.util.Locale.ROOT, frame / (60 * FPS), frame / FPS % 60, frame % FPS
)

@Serializable
data class Track(val id: Int, val audio: Boolean, val hidden: Boolean = false, val muted: Boolean = false)

@Serializable
enum class Kind { VIDEO, AUDIO, IMAGE }

@Serializable
data class Source(val file: String, val name: String, val kind: Kind, val durationUs: Long, val sound: Boolean) {
    val frames get() = ((durationUs * FPS + 500) / 1_000_000L).toInt()

    fun validate() {
        require(Regex("[a-f0-9-]{36}\\.(mp4|m4a|png|jpg|webp)").matches(file))
        require(name.length <= 256 && durationUs in 1..us(LIMIT) && frames > 0)
        require(when (kind) {
            Kind.AUDIO -> sound
            Kind.IMAGE -> !sound
            Kind.VIDEO -> true
        })
    }
}

@Serializable
data class Sound(
    val volume: Int = 100, val muted: Boolean = false,
    val fadeIn: Int = 0, val fadeOut: Int = 0,
    val effect: String = "none", val amount: Int = 50
) {
    companion object { const val MAX_VOLUME = 400 }

    fun trimmed(length: Int) = copy(fadeIn = fadeIn.coerceAtMost(length), fadeOut = fadeOut.coerceAtMost(length))

    fun draggedVolume(dy: Float) = (volume - kotlin.math.round(dy * 2).toInt()).coerceIn(0, MAX_VOLUME)

    fun gain(frame: Double, length: Int): Double {
        if (muted) return 0.0
        val up = if (fadeIn == 0) 1.0 else frame / fadeIn
        val down = if (fadeOut == 0) 1.0 else (length - frame) / fadeOut
        return minOf(1.0, up, down).coerceAtLeast(0.0) * volume / 100
    }
}

@Serializable
enum class Stream { SOURCE, PICTURE, SOUND }

@Serializable
data class Join(val style: String, val frames: Int) {
    fun gain(progress: Double): Double {
        val t = progress.coerceIn(0.0, 1.0)
        return when (style) {
            "equalPower" -> kotlin.math.sin(t * Math.PI / 2)
            "smooth" -> t * t * (3 - 2 * t)
            "dip" -> maxOf(0.0, 2 * t - 1)
            else -> t
        }
    }

    companion object {
        val picture = mapOf("black" to "Dip to black", "white" to "Dip to white")
        val audio = mapOf("dissolve" to "Linear", "equalPower" to "Equal power",
            "smooth" to "Smooth", "dip" to "Dip to silence")
    }
}

@Serializable
data class Clip(
    val source: Source, val track: Int, val start: Int,
    val first: Int = 0, val frames: Int = source.frames,
    val id: String = UUID.randomUUID().toString(),
    val fill: Boolean = false, val zoom: Int = 100, val x: Int = 0, val y: Int = 0,
    val sound: Sound = Sound(),
    val stream: Stream = Stream.SOURCE, val incoming: Join? = null,
    val grade: Grade? = null,
    val timing: Timing? = null
) {
    val audioOnly get() = stream == Stream.SOUND || source.kind == Kind.AUDIO
    val hasAudio get() = stream != Stream.PICTURE && source.sound
    val overlap get() = incoming?.frames ?: 0
    val end get() = start + frames
    fun contains(frame: Int) = frame in start until end
    fun trim(from: Int, until: Int): Clip {
        require(from in 0 until until && until <= trimLimit) { "Trim inside the source." }
        return copy(start = start + from - first, first = from, frames = until - from,
            sound = sound.trimmed(until - from))
    }
}

// Null clips represent black between edits. Offsets are into the retimed source, including trims.
data class Span(val clip: Clip?, val start: Int, val frames: Int) {
    val first get() = if (clip == null) 0 else clip.first + start - clip.start
}

@Serializable
data class Timeline(
    val version: Int = 1,
    val vertical: Boolean = true,
    val tracks: List<Track> = listOf(Track(0, true), Track(1, false), Track(2, false)),
    val clips: List<Clip> = emptyList(),
    val captions: CaptionTrack = CaptionTrack(),
    val mixer: Mixer? = null,
    val graphics: List<Graphic> = emptyList(),
    val markers: List<Int> = emptyList(),
    val titles: List<Title> = emptyList(),
    val adjustments: List<Adjustment> = emptyList()
) {
    val duration get() = clips.maxOfOrNull { it.end } ?: 0
    val files get() = clips.map { it.source.file }.distinct()
    fun track(id: Int) = tracks.first { it.id == id }
    fun label(t: Track) = (if (t.audio) "A" else "V") + tracks.takeWhile { it.id <= t.id }.count { it.audio == t.audio }
    fun onTrack(id: Int) = clips.filter { it.track == id }.sortedBy { it.start }

    private fun formatVersion(items: List<Clip>) = when {
        items.any { it.sound.volume > 200 } -> 11
        mixer != null -> 10
        graphics.isNotEmpty() -> 9
        markers.isNotEmpty() || titles.isNotEmpty() || adjustments.isNotEmpty() ||
            captions.animation != "Auto" || items.any { it.timing != null } -> 7
        items.any { it.grade != null } -> 3
        items.any { it.stream != Stream.SOURCE || it.incoming != null } -> 2
        else -> 1
    }

    fun revised() = copy(version = formatVersion(clips)).checked()

    fun checked(): Timeline {
        graphics.validateGraphics()
        mixer?.validate(tracks.indices)
        captions.validate()
        validateRhythm()
        require(version == formatVersion(clips)) { "This project requires a different version of Cutkind." }
        require(tracks.size in 3..256 && tracks.map { it.id } == tracks.indices.toList())
        require(tracks[0].audio && !tracks[1].audio && !tracks[2].audio)
        require(clips.size <= 10_000 && clips.distinctBy { it.id }.size == clips.size)
        val media = mutableMapOf<String, Source>()
        for (c in clips) {
            c.source.validate()
            c.grade?.let { require(!c.audioOnly && it.valid()) { "Invalid color grade." } }
            require(media.getOrPut(c.source.file) { c.source } == c.source)
            require(c.id.length in 1..64)
            require(c.track in tracks.indices && tracks[c.track].audio == c.audioOnly)
            require(c.stream == Stream.SOURCE || (c.source.kind == Kind.VIDEO && c.source.sound))
            c.incoming?.let {
                require(it.frames in 2 until c.frames && it.style in (if (c.audioOnly) Join.audio else Join.picture))
            }
            c.timing?.let {
                require(c.source.kind == Kind.VIDEO && it.sourceStart in 0..c.source.frames &&
                    it.sourceFrames in 1..c.source.frames - it.sourceStart)
            }
            require(c.frames in 1..minOf(LIMIT, c.trimLimit) && c.first in 0..c.trimLimit - c.frames)
            require(c.start in 0..LIMIT - c.frames) { "Keep clips inside the 12-hour timeline." }
            require(c.zoom in 25..400 && c.x in -1000..1000 && c.y in -1000..1000)
            with(c.sound) {
                require(volume in 0..Sound.MAX_VOLUME && fadeIn in 0..c.frames && fadeOut in 0..c.frames)
                require(effect in listOf("none", "echo", "slapback", "room", "tremolo"))
                require(amount in 1..if (effect == "echo") 90 else 100)
            }
        }
        for (lane in clips.groupBy { it.track }.values) {
            val ordered = lane.sortedBy { it.start }
            require(ordered.first().incoming == null) { "Remove the transition before moving this clip." }
            for ((a, b) in ordered.zipWithNext()) {
                if (b.incoming == null) require(a.end <= b.start) {
                    "Clips overlap. Choose a free position or another track."
                } else require(a.end == b.start + b.overlap && a.overlap + b.overlap < a.frames) {
                    "Remove or shorten the transition at this cut first."
                }
            }
        }
        return this
    }

    fun addTrack(audio: Boolean) = copy(tracks = tracks + Track(tracks.size, audio)).checked()
    fun update(track: Track) = copy(tracks = tracks.map { if (it.id == track.id) track else it }).checked()
    fun replace(clip: Clip) = withClips(clips.map { if (it.id == clip.id) clip else it })
    private fun withClips(updated: List<Clip>): Timeline {
        return copy(clips = updated, version = formatVersion(updated)).checked()
    }

    fun delete(id: String): Timeline {
        val removed = clips.first { it.id == id }
        return withClips(clips.filterNot { it.id == id }.map {
            if (it.track == removed.track && it.start + it.overlap == removed.end) it.copy(incoming = null) else it
        })
    }

    fun extractAudio(id: String): Timeline {
        val video = clips.first { it.id == id }
        require(video.source.kind == Kind.VIDEO && !video.audioOnly && video.hasAudio)
        val occupied = clips.filter { it.start < video.end && it.end > video.start }.map { it.track }.toSet()
        val free = tracks.firstOrNull { it.audio && it.id !in occupied }?.id
        val next = if (free == null) addTrack(true) else this
        val audio = Clip(video.source, free ?: tracks.size, video.start, video.first, video.frames,
            sound = video.sound, stream = Stream.SOUND, timing = video.timing)
        return next.withClips(clips.map {
            if (it.id == id) it.copy(stream = Stream.PICTURE, sound = Sound()) else it
        } + audio)
    }

    fun outgoing(c: Clip) = clips.find {
        it.track == c.track && it.start > c.start && it.start < c.end
    }?.incoming

    fun joinLimit(c: Clip): Int {
        val before = clips.find { it.track == c.track && it.end == c.start + c.overlap } ?: return 0
        return (minOf(before.frames - before.overlap, c.frames - (outgoing(c)?.frames ?: 0)) - 1).coerceAtLeast(0)
    }

    fun transition(c: Clip, join: Join?): Timeline {
        require(c in clips && (join == null || join.frames in 2..joinLimit(c)))
        val delta = c.overlap - (join?.frames ?: 0)
        return withClips(clips.map {
            if (it.track != c.track || it.start < c.start) it
            else it.copy(start = it.start + delta, incoming = if (it.id == c.id) join else it.incoming)
        })
    }

    fun canSplit(c: Clip, frame: Int) = frame > c.start + c.overlap && frame < c.end - (outgoing(c)?.frames ?: 0)

    fun add(sources: List<Source>, target: Int? = null): Timeline {
        val result = clips.toMutableList()
        for (source in sources) {
            val audio = source.kind == Kind.AUDIO
            val lane = target?.takeIf { track(it).audio == audio } ?: if (audio) 0 else 1
            val start = result.filter { it.track == lane }.maxOfOrNull { it.end } ?: 0
            result.add(Clip(source, lane, start))
        }
        return copy(clips = result).checked()
    }

    fun split(id: String, frame: Int): Timeline {
        val clip = clips.first { it.id == id }
        val cut = frame - clip.start
        require(canSplit(clip, frame)) { "Move the playhead inside the selected clip." }
        val left = clip.copy(frames = cut, sound = clip.sound.copy(fadeOut = 0).trimmed(cut))
        val right = clip.copy(id = UUID.randomUUID().toString(), start = frame, first = clip.first + cut, incoming = null,
            frames = clip.frames - cut, sound = clip.sound.copy(fadeIn = 0).trimmed(clip.frames - cut))
        return copy(clips = clips - clip + left + right).checked()
    }

    fun swap(clip: Clip, step: Int): Timeline {
        val lane = onTrack(clip.track)
        val other = lane[lane.indexOf(clip) + step]
        val (left, right) = if (step < 0) other to clip else clip to other
        return copy(clips = clips - left - right + right.copy(start = left.start) +
            left.copy(start = right.end - left.frames)).checked()
    }

    // Resolve cuts to one video sequence. Higher tracks cover lower tracks until they end.
    // Audio is mixed independently so a cutaway never interrupts the underlying voice.
    fun picture(): List<Span> {
        // Dips use only one source on each side of the midpoint. Keep its
        // original source offset while the other side is fully covered.
        val video = clips.filter { !it.audioOnly && !track(it.track).hidden }
        val events = video.groupBy { it.start + it.overlap / 2 }
        val active = java.util.TreeMap<Int, Clip>()
        val spans = mutableListOf<Span>()
        var start = 0
        for (end in (events.keys + video.map { it.end } + duration).sorted()) {
            if (end > start) {
                val visible = active.lastEntry()?.value
                val last = spans.lastOrNull()
                if (last != null && last.clip == visible) spans[spans.lastIndex] = last.copy(frames = end - last.start)
                else spans.add(Span(visible, start, end - start))
            }
            active.values.removeAll { it.end <= end }
            events[end]?.forEach { active[it.track] = it }
            start = end
        }
        return spans
    }

    fun audible(): List<List<Clip>> {
        val groups = clips.filter {
            it.hasAudio && !track(it.track).muted && !it.sound.muted && it.sound.volume > 0
        }.groupBy { it.track }
        // Media3 items in one sequence cannot overlap. Reuse the first
        // available sequence for each sound, including alternating joins.
        return groups.values.flatMap { group ->
            val lanes = mutableListOf<MutableList<Clip>>()
            for (clip in group.sortedBy { it.start }) {
                val lane = lanes.firstOrNull { it.last().end <= clip.start }
                    ?: mutableListOf<Clip>().also { lanes.add(it) }
                lane.add(clip)
            }
            lanes
        }
    }
}
