// SPDX-License-Identifier: GPL-3.0-or-later
import AVFoundation

// Each section maps a contiguous source range to project time. Intersect in
// project time first so a split inside a speed interval keeps the same phase.
struct TimingMap {
    let source: CMTimeRange
    let target: CMTimeRange
    let frozen: Bool

    func intersectingSource(_ available: CMTimeRange) -> TimingMap? {
        let overlap = CMTimeRangeGetIntersection(source, otherRange: available)
        guard overlap.duration > .zero else { return nil }
        if overlap == source { return self }
        let first = CMTimeMapTimeFromRangeToRange(overlap.start, fromRange: source, toRange: target)
        let end = CMTimeMapTimeFromRangeToRange(overlap.end, fromRange: source, toRange: target)
        return TimingMap(source: overlap, target: CMTimeRange(start: first, end: end), frozen: frozen)
    }

    func insert(on track: AVMutableCompositionTrack, from asset: AVAssetTrack,
                delay: CMTime = .zero, until: CMTime? = nil) throws {
        let start = target.start + delay
        let duration = min(target.duration, (until ?? target.end + delay) - start)
        guard duration > .zero else { return }
        var cut = source
        if duration != target.duration {
            cut.duration = CMTimeMultiplyByFloat64(source.duration, multiplier: duration.seconds / target.duration.seconds)
        }
        try track.insertTimeRange(cut, of: asset, at: start)
        if cut.duration != duration {
            track.scaleTimeRange(CMTimeRange(start: start, duration: cut.duration), toDuration: duration)
        }
    }
}

extension Clip {
    func mappings(in range: CMTimeRange, cursor: CMTime, output: Range<Int>) throws -> [TimingMap] {
        let curve = curve
        guard range.start + .frame(curve.sourceStart + curve.sourceFrames) <= range.end else {
            throw EditError("The trim exceeds its source.")
        }
        if ramp == nil {
            let duration = CMTime.frame(output.count)
            let cut = CMTimeRange(start: range.start + .frame(first + output.lowerBound), duration: duration)
            let target = CMTimeRange(start: cursor + .frame(output.lowerBound), duration: duration)
            return [TimingMap(source: cut, target: target, frozen: false)]
        }
        let offset = first
        let window = (offset + output.lowerBound)..<(offset + output.upperBound)
        return curve.spans.compactMap { span in
            let visible = span.output.clamped(to: window)
            guard !visible.isEmpty else { return nil }
            let start = range.start + .frame(curve.sourceStart + span.source.lowerBound)
            let source: CMTimeRange
            if span.frozen {
                // Sample less than a frame even for high frame-rate footage.
                source = CMTimeRange(start: start, duration: CMTime(value: 1, timescale: 600))
            } else {
                func point(_ frame: Int) -> CMTime {
                    if frame == span.output.lowerBound { return start }
                    if frame == span.output.upperBound { return start + .frame(span.source.count) }
                    return start + CMTime(value: Int64((frame - span.output.lowerBound) * span.source.count),
                                   timescale: CMTimeScale(Timeline.fps * span.output.count))
                }
                source = CMTimeRange(start: point(visible.lowerBound), end: point(visible.upperBound))
            }
            let target = CMTimeRange(start: cursor + .frame(visible.lowerBound - offset), duration: .frame(visible.count))
            return TimingMap(source: source, target: target, frozen: span.frozen)
        }
    }
}
