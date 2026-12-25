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

    private var dry: [UUID: AVCompositionTrack] = [:]
    private var pending: [(UUID, ([Float]?) throws -> Void)] = []

    func mix(_ draft: Timeline) throws -> AVAudioMix? {
        guard needsMix || draft.mixer != nil else { return nil }
        let curves = try draft.mixer?.curves(draft) { clip, start in
            guard let track = dry[clip.id] else { return [Float](repeating: 0, count: clip.frames) }
            return try Mixer.analyse(composition, track: track, start: start, frames: clip.frames)
        }
        for (id, apply) in pending {
            try apply(curves?[id])
        }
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

    func insert(_ source: AVAssetTrack, spans: [TimingMap], clip: Clip,
                outgoing: AudioJoin?, cursor: CMTime) throws {
        guard let start = spans.first?.target.start, let end = spans.last?.target.end else { return }
        let duration = end - start
        let sound = clip.sound ?? ClipSound()
        let silence = clip.ramp?.spans.first(where: \.frozen).map {
            Double($0.output.lowerBound - clip.first)..<Double($0.output.upperBound - clip.first)
        }
        let envelope = Envelope(sound: sound, incoming: clip.incoming, outgoing: outgoing,
                                length: clip.frames, start: start - cursor, duration: duration, silence: silence)
        if clip.ramp != nil || clip.sound != nil || clip.incoming != nil || outgoing != nil { needsMix = true }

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
            if delay < duration { taps.append((delay, weight * Double(sound.amount) / 100)) }
        }
        let gain = Double(sound.volume) / 100 / taps.reduce(0) { $0 + $1.1 }
        for (delay, weight) in taps {
            let lane = try lane(from: start + delay, to: end)
            var limit = end
            // Keep every reflection on its own side of a silent hold.
            for (index, span) in spans.enumerated() {
                try Task.checkCancellation()
                if index == 0 || spans[index - 1].target.end < span.target.start {
                    var i = index
                    while i + 1 < spans.count, spans[i + 1].target.start == spans[i].target.end { i += 1 }
                    limit = spans[i].target.end
                }
                try span.insert(on: lane.track, from: source, delay: delay, until: limit)
            }
            if delay == .zero { dry[clip.id] = lane.track }
            pending.append((clip.id, { curve in
                try envelope.apply(to: lane.levels, at: start, delay: delay, gain: gain * weight, curve: curve)
            }))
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
    let silence: Range<Double>?

    // Work in fractional project frames so even a two-frame dip reaches zero.
    func apply(to levels: AVMutableAudioMixInputParameters, at origin: CMTime,
               delay: CMTime, gain: Double, curve: [Float]?) throws {
        let fps = Double(Timeline.fps)
        let first = start.seconds * fps
        let last = first + duration.seconds * fps
        let begin = first + delay.seconds * fps
        let fadeIn = min(Double(sound.fadeIn), last - first)
        let fadeOut = min(Double(sound.fadeOut), last - first)
        var points: Set<Double> = [first + fadeIn, last - fadeOut, last]
        // Leave a 2 ms guard on either side of a hold and ramp over another
        // 2 ms so resampling and AAC padding cannot click into the silence.
        let edge = 0.002 * fps
        if let silence {
            points.formUnion([silence.lowerBound - 2 * edge, silence.lowerBound - edge,
                              silence.upperBound + edge, silence.upperBound + 2 * edge])
        }
        if fadeIn + fadeOut > last - first {
            points.insert(first + (last - first) * fadeIn / (fadeIn + fadeOut))
        }
        for step in 0...24 {
            let fraction = Double(step) / 24
            if let incoming { points.insert(Double(incoming.frames) * fraction) }
            if let outgoing { points.insert(Double(length) - Double(outgoing.frames) * fraction) }
        }
        if let curve {
            // Skip constant regions without creating a ramp per frame.
            for i in 1..<length where curve[i] != curve[i - 1] || curve[i] != curve[i + 1] {
                points.insert(Double(i))
            }
        }
        func level(_ t: Double) -> Float {
            let rising = fadeIn > 0 ? (t - first) / fadeIn : 1
            let falling = fadeOut > 0 ? (last - t) / fadeOut : 1
            var value = gain * min(1, rising, falling)
            if let silence {
                let distance = max(silence.lowerBound - t, t - silence.upperBound)
                value *= min(1, max(0, distance / edge - 1))
            }
            if let curve {
                let f = min(Double(length), max(0, t))
                let i = min(length - 1, Int(f))
                value *= Double(curve[i]) + Double(curve[i + 1] - curve[i]) * (f - Double(i))
            }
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
