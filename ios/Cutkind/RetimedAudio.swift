// SPDX-License-Identifier: GPL-3.0-or-later
import AVFoundation

// AVComposition's variable-rate audio can carry samples from one section
// into the next, even across an empty edit. Bake only the dry retimed sound
// into an ephemeral PCM track. All gain, effects and mixing remain editable.
final class RetimedAudio {
    private let source: URL
    private let curve: SpeedRamp
    private let first, frames: Int
    private let url = URL.temporaryDirectory.appending(path: UUID().uuidString + ".caf")
    private lazy var rendered = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
    private static let rate = 48_000

    init(source: URL, clip: Clip) {
        self.source = source
        curve = clip.curve
        first = clip.first
        frames = clip.frames
    }

    deinit { try? FileManager.default.removeItem(at: url) }

    func matches(source: URL, clip: Clip) -> Bool {
        self.source == source && curve == clip.curve && first == clip.first && frames == clip.frames
            && FileManager.default.fileExists(atPath: url.path)
    }

    func track() async throws -> AVAssetTrack {
        guard let track = try await rendered.loadTracks(withMediaType: .audio).first else {
            throw EditError("Can’t read the retimed audio.")
        }
        return track
    }

    func render(asset: AVURLAsset, track: AVAssetTrack, spans: [TimingMap], cursor: CMTime) throws {
        guard let first = spans.first, let last = spans.last else { return }
        let reader = try AVAssetReader(asset: asset)
        reader.timeRange = CMTimeRange(start: first.source.start, end: last.source.end)
        let output = AVAssetReaderAudioMixOutput(audioTracks: [track], audioSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsNonInterleaved: false, AVSampleRateKey: Self.rate, AVNumberOfChannelsKey: 2
        ])
        let failure = EditError("Can’t retime this audio.")
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { throw failure }
        reader.add(output)
        guard reader.startReading() else { throw reader.error ?? failure }
        defer { if reader.status == .reading { reader.cancelReading() } }

        guard let format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: Double(Self.rate),
                                         channels: 2, interleaved: true) else { throw failure }
        let file = try AVAudioFile(forWriting: url, settings: format.settings)
        let capacity = 4096
        guard let block = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(capacity)),
              let channels = block.floatChannelData else { throw failure }
        let rate = Double(Self.rate)
        var input = [Float]()
        var start = 0, end = 0
        // Carry the previous stereo pair across decode buffers for interpolation.
        func advance() throws -> Bool {
            guard let buffer = output.copyNextSampleBuffer() else {
                guard reader.status == .completed else { throw reader.error ?? failure }
                return false
            }
            try Task.checkCancellation()
            guard let data = buffer.dataBuffer, buffer.presentationTimeStamp.isNumeric else { throw failure }
            let bytes = CMBlockBufferGetDataLength(data)
            let count = buffer.numSamples
            guard count > 0, bytes == count * 2 * MemoryLayout<Float>.stride else { throw failure }
            let previous = end
            let left = input.isEmpty ? 0 : input[(end - start) * 2]
            let right = input.isEmpty ? 0 : input[(end - start) * 2 + 1]
            start = Int((buffer.presentationTimeStamp.seconds * rate).rounded())
            end = start + count
            if input.count < 2 + count * 2 { input = [Float](repeating: 0, count: 2 + count * 2) }
            input[0] = previous == start ? left : 0
            input[1] = previous == start ? right : 0
            let status = input.withUnsafeMutableBufferPointer {
                CMBlockBufferCopyDataBytes(data, atOffset: 0, dataLength: bytes, destination: $0.baseAddress! + 2)
            }
            guard status == 0 else { throw failure }
            return true
        }

        var position = 0
        func write(until limit: Int, from span: TimingMap? = nil) throws {
            let origin = position
            let source = (span?.source.start.seconds ?? 0) * rate
            let step = (span?.source.duration.seconds ?? 0) * rate / Double(max(1, limit - origin))
            while position < limit {
                try Task.checkCancellation()
                let count = min(capacity, limit - position)
                block.frameLength = AVAudioFrameCount(count)
                channels[0].update(repeating: 0, count: count)
                channels[1].update(repeating: 0, count: count)
                if span != nil {
                    for i in 0..<count {
                        let sample = source + Double(position + i - origin) * step
                        let index = Int(floor(sample))
                        while index + 1 >= end && reader.status == .reading {
                            if try !advance() { break }
                        }
                        guard !input.isEmpty, index >= start - 1, index < end else { continue }
                        let a = (1 + index - start) * 2
                        let b = index + 1 < end ? a + 2 : a
                        let mix = Float(sample - Double(index))
                        channels[0][i] = input[a] + (input[b] - input[a]) * mix
                        channels[1][i] = input[a + 1] + (input[b + 1] - input[a + 1]) * mix
                    }
                }
                try file.write(from: block)
                position += count
            }
        }
        // Anchor each boundary to the timeline rather than accumulating
        // rounded sample counts. Unmapped time, including a hold, stays silent.
        for span in spans {
            try write(until: Int(((span.target.start - cursor).seconds * rate).rounded()))
            try write(until: Int(((span.target.end - cursor).seconds * rate).rounded()), from: span)
        }
        try write(until: frames * Self.rate / Timeline.fps)
    }
}
