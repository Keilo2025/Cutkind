// SPDX-License-Identifier: GPL-3.0-or-later
import AVFoundation

// Each lane is reused after its last sound ends. Two overlapping clips with
// three reflections each need at most eight tracks, regardless of edit count.
final class Soundtrack {
    private struct Lane {
        let track: AVMutableCompositionTrack
        let levels: AVMutableAudioMixInputParameters
        var end: CMTime
    }
    private var lanes: [Lane] = []
    private let composition: AVMutableComposition
    private var needsMix = false

    init(_ composition: AVMutableComposition) { self.composition = composition }

    var mix: AVAudioMix? {
        guard needsMix else { return nil }
        let result = AVMutableAudioMix()
        result.inputParameters = lanes.map(\.levels)
        return result
    }

    private func lane(from start: CMTime, to end: CMTime) throws -> Lane {
        if let i = lanes.firstIndex(where: { $0.end <= start }) {
            lanes[i].end = end
            return lanes[i]
        }
        guard let track = composition.addMutableTrack(withMediaType: .audio,
                                                       preferredTrackID: kCMPersistentTrackID_Invalid)
        else { throw EditError("Can’t add the audio track.") }
        let lane = Lane(track: track, levels: AVMutableAudioMixInputParameters(track: track), end: end)
        lanes.append(lane)
        return lane
    }

    func insert(_ source: AVAssetTrack, range: CMTimeRange, at start: CMTime, clip: Clip,
                outgoing: AudioJoin?, cursor: CMTime) throws {
        let sound = clip.sound ?? ClipSound()
        let envelope = Envelope(sound: sound, incoming: clip.incoming, outgoing: outgoing,
                                length: clip.frames, start: start - cursor, duration: range.duration)
        if clip.sound != nil || clip.incoming != nil || outgoing != nil { needsMix = true }

        // Delayed copies use the same trim and final gain envelope as the dry
        // signal. A reflection cannot spill past a fade, cut or muted section.
        let reflections: [(Int, Double)]
        switch sound.effect {
        case .echo: reflections = [(280, 1), (560, 0.45)]
        case .slapback: reflections = [(92, 1)]
        case .room: reflections = [(31, 0.65), (53, 0.42), (79, 0.26)]
        case .none, .tremolo: reflections = []
        }
        var taps: [(CMTime, Double)] = [(.zero, 1)]
        for (ms, weight) in reflections where sound.amount > 0 {
            let delay = CMTime(value: Int64(ms), timescale: 1000)
            if delay < range.duration { taps.append((delay, weight * Double(sound.amount) / 100)) }
        }
        let gain = Double(sound.volume) / 100 / taps.reduce(0) { $0 + $1.1 }
        let end = start + range.duration
        for (delay, weight) in taps {
            let lane = try lane(from: start + delay, to: end)
            let cut = CMTimeRange(start: range.start, duration: range.duration - delay)
            try lane.track.insertTimeRange(cut, of: source, at: start + delay)
            try envelope.apply(to: lane.levels, at: start, delay: delay, gain: gain * weight)
        }
    }
}

private struct Envelope {
    let sound: ClipSound
    let incoming: AudioJoin?
    let outgoing: AudioJoin?
    let length: Int
    let start: CMTime
    let duration: CMTime

    // Work in fractional project frames so even a two-frame dip reaches zero.
    func apply(to levels: AVMutableAudioMixInputParameters, at origin: CMTime,
               delay: CMTime, gain: Double) throws {
        let fps = Double(Timeline.fps)
        let first = start.seconds * fps
        let last = first + duration.seconds * fps
        let begin = first + delay.seconds * fps
        let fadeIn = min(Double(sound.fadeIn), last - first)
        let fadeOut = min(Double(sound.fadeOut), last - first)
        var points: Set<Double> = [first + fadeIn, last - fadeOut, last]
        if fadeIn + fadeOut > last - first {
            points.insert(first + (last - first) * fadeIn / (fadeIn + fadeOut))
        }
        for step in 0...24 {
            let fraction = Double(step) / 24
            if let incoming { points.insert(Double(incoming.frames) * fraction) }
            if let outgoing { points.insert(Double(length) - Double(outgoing.frames) * fraction) }
        }
        func level(_ t: Double) -> Float {
            let rising = fadeIn > 0 ? (t - first) / fadeIn : 1
            let falling = fadeOut > 0 ? (last - t) / fadeOut : 1
            var value = gain * min(1, rising, falling)
            if let incoming { value *= incoming.style.gain(min(1, t / Double(incoming.frames))) }
            if let outgoing {
                value *= outgoing.style.gain(min(1, (Double(length) - t) / Double(outgoing.frames)))
            }
            if sound.effect == .tremolo {
                let phase = t.truncatingRemainder(dividingBy: 6) / 3
                value *= 1 - Double(sound.amount) / 100 * (1 - abs(1 - phase))
            }
            return Float(max(0, value))
        }

        var time = origin + delay
        var volume = level(begin)
        func ramp(to t: Double) {
            let next = t == last ? origin + duration
                : origin + CMTime(seconds: (t - first) / fps, preferredTimescale: 60000)
            guard next > time else { return }
            let target = level(t)
            levels.setVolumeRamp(fromStartVolume: volume, toEndVolume: target,
                                 timeRange: CMTimeRange(start: time, end: next))
            time = next
            volume = target
        }
        var beat = (floor(begin / 3) + 1) * 3
        for t in points.sorted() where t > begin && t <= last {
            if sound.effect == .tremolo {
                while beat < t {
                    try Task.checkCancellation()
                    ramp(to: beat)
                    beat += 3
                }
            }
            ramp(to: t)
        }
    }
}
