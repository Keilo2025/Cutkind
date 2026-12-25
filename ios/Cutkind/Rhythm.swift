// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

struct SpeedKey: Equatable, Codable {
    var frame: Int
    var speed: Int
}

struct Freeze: Equatable, Codable {
    var frame: Int
    var frames: Int
}

// The full curve stays anchored to the original trim. Splits and trims select
// output ranges within it, so cutting through a ramp or hold never restarts it.
struct SpeedRamp: Equatable, Codable {
    var sourceStart: Int
    var sourceFrames: Int
    var keys: [SpeedKey] = []
    var freeze: Freeze?

    struct Span: Equatable {
        var source: Range<Int>
        var output: Range<Int>
        var frozen: Bool

        func sourceFrame(at frame: Int) -> Int {
            source.lowerBound + (frame - output.lowerBound) * source.count / output.count
        }
    }

    func validate(sourceLength: Int) throws {
        guard sourceStart >= 0, sourceStart < sourceLength, (1...sourceLength - sourceStart).contains(sourceFrames),
              keys.count <= 64, keys.allSatisfy({ (0...sourceFrames).contains($0.frame) && (25...400).contains($0.speed) }),
              zip(keys, keys.dropFirst()).allSatisfy({ $0.frame < $1.frame }) else {
            throw EditError("Check the speed keys and the source trim.")
        }
        if let freeze, !(0..<sourceFrames).contains(freeze.frame) || !(1...300).contains(freeze.frames) {
            throw EditError("Freeze a frame inside the clip for 1 to 300 frames.")
        }
    }

    func speed(at frame: Double) -> Double {
        guard let first = keys.first, let last = keys.last else { return 100 }
        guard frame > Double(first.frame) else { return Double(first.speed) }
        for (a, b) in zip(keys, keys.dropFirst()) where frame <= Double(b.frame) {
            return Double(a.speed) + Double(b.speed - a.speed) * (frame - Double(a.frame)) / Double(b.frame - a.frame)
        }
        return Double(last.speed)
    }

    var spans: [Span] {
        var boundaries: Set<Int> = [0, sourceFrames]
        boundaries.formUnion(keys.map(\.frame))
        if let freeze { boundaries.insert(freeze.frame) }
        let cuts = boundaries.sorted()
        var result = [Span]()
        var exact = 0.0, end = 0
        for (a, b) in zip(cuts, cuts.dropFirst()) {
            if let freeze, freeze.frame == a {
                result.append(Span(source: a..<(a + 1), output: end..<(end + freeze.frames), frozen: true))
                exact += Double(freeze.frames)
                end += freeze.frames
            }
            let from = speed(at: Double(a)), to = speed(at: Double(b))
            let parts = from == to ? 1 : min(60, max(1, (b - a) / 6))
            for i in 0..<parts {
                let start = a + i * (b - a) / parts, stop = a + (i + 1) * (b - a) / parts
                let midpoint = Double(start + stop - 2 * a) / Double(2 * (b - a))
                exact += Double(stop - start) * 100 / (from + (to - from) * midpoint)
                let next = max(end + 1, Int(exact.rounded()))
                result.append(Span(source: start..<stop, output: end..<next, frozen: false))
                end = next
            }
        }
        return result
    }

    var duration: Int { spans.last?.output.upperBound ?? 0 }

    func sourceOffset(at frame: Int) -> Int {
        guard let span = spans.first(where: { $0.output.contains(frame) }) else {
            return frame < 0 ? 0 : sourceFrames
        }
        return span.sourceFrame(at: frame)
    }

    func outputOffset(at frame: Int) -> Int {
        guard let span = spans.first(where: { $0.source.contains(frame) }) else {
            return frame < 0 ? 0 : duration
        }
        return span.output.lowerBound + (frame - span.source.lowerBound) * span.output.count / span.source.count
    }
}

extension Clip {
    var curve: SpeedRamp { ramp ?? SpeedRamp(sourceStart: first, sourceFrames: frames) }
    var trimLimit: Int { ramp?.duration ?? sourceFrames }

    func sourceFrame(at offset: Int) -> Int {
        guard let ramp else { return first + offset }
        return ramp.sourceStart + ramp.sourceOffset(at: first + offset)
    }

    mutating func retime(_ next: SpeedRamp) {
        let old = curve
        guard old != next else { return }
        let begin = ramp == nil ? 0 : old.sourceOffset(at: first)
        let finish = ramp == nil ? old.sourceFrames : old.sourceOffset(at: end)
        if next.keys.isEmpty && next.freeze == nil {
            first = old.sourceStart + begin
            frames = max(1, finish - begin)
            ramp = nil
        } else {
            first = next.outputOffset(at: begin)
            frames = max(1, next.outputOffset(at: finish) - first)
            ramp = next
        }
        clampFades()
    }
}

extension Timeline {
    var hasRhythm: Bool {
        markers != nil || titles != nil || adjustments != nil || captions?.animation != nil ||
            clips.contains { $0.ramp != nil } || audio?.contains { $0.clip.ramp != nil } == true
    }

    func validateRhythm() throws {
        if let markers {
            guard markers.count <= 10_000, markers.allSatisfy({ (0..<Self.limit).contains($0) }),
                  zip(markers, markers.dropFirst()).allSatisfy(<) else { throw EditError("Invalid markers.") }
        }
        if let titles {
            try CaptionTrack(cues: titles.map(\.cue)).validate()
            guard titles.allSatisfy({ $0.format.valid }) else { throw EditError("Invalid title style.") }
        }
        if let adjustments {
            guard adjustments.count <= 64, Set(adjustments.map(\.id)).count == adjustments.count,
                  adjustments.allSatisfy({ $0.start >= 0 && $0.start < $0.end && $0.end <= Self.limit &&
                      (0...100).contains($0.amount) }) else { throw EditError("Invalid adjustment layer.") }
        }
    }

    mutating func toggleMarker(at frame: Int) {
        guard (0..<duration).contains(frame) else { return }
        var result = Set(markers ?? [])
        if !result.contains(frame), result.count < 10_000 { result.insert(frame) }
        else { result.remove(frame) }
        markers = result.isEmpty ? nil : result.sorted()
    }

    @discardableResult
    mutating func addBeats(at origin: Int, bpm: Int) -> Bool {
        guard (30...300).contains(bpm), (0..<duration).contains(origin) else { return false }
        var result = Set(markers ?? [])
        let end = duration
        var i = 0
        while true {
            let at = origin + (i * 1800 + bpm / 2) / bpm
            if at >= end { break }
            result.insert(at)
            guard result.count <= 10_000 else { return false }
            i += 1
        }
        markers = result.sorted()
        return true
    }

    func nearestMarker(to frame: Int, split: Bool = false) -> Int? {
        let i = index(at: frame)
        guard clips.indices.contains(i) else { return nil }
        let minimum = split ? start(i) + clips[i].overlap + 1 : 0
        let maximum = split ? start(i + 1) : duration
        return markers?.lazy.filter { $0 >= minimum && $0 < maximum }
            .min { abs($0 - frame) < abs($1 - frame) }
    }
}
