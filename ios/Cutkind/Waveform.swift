// SPDX-License-Identifier: GPL-3.0-or-later
import Accelerate
import AVFoundation

enum Waveform {
    // Read the same composition and gain ramps as preview, including any overlaps.
    // Keep one RMS value per bar, never the entire decoded soundtrack.
    static func read(_ movie: Movie, frames: Int, columns: Int,
                     progress: (@MainActor ([Float]) -> Void)? = nil) async throws -> [Float] {
        try await read(asset: movie.composition, mix: movie.audioMix, frames: frames,
                       columns: columns, progress: progress)
    }

    static func read(asset: AVAsset, mix: AVAudioMix? = nil, frames: Int, columns: Int,
                     progress: (@MainActor ([Float]) -> Void)? = nil) async throws -> [Float] {
        guard frames > 0, columns > 0 else { return [] }
        let tracks = try await asset.loadTracks(withMediaType: .audio)
        guard !tracks.isEmpty else { return [] }

        let rate = 24_000
        let length = frames * rate / Timeline.fps
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderAudioMixOutput(audioTracks: tracks, audioSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true, AVLinearPCMIsNonInterleaved: false,
            AVSampleRateKey: rate, AVNumberOfChannelsKey: 1
        ])
        output.audioMix = mix
        output.alwaysCopiesSampleData = false
        let failure = EditError("Waveform unavailable")
        guard reader.canAdd(output) else { throw failure }
        reader.add(output)
        guard reader.startReading() else { throw reader.error ?? failure }
        defer { if reader.status == .reading { reader.cancelReading() } }

        var energy = [Float](repeating: 0, count: columns)
        let samplesPerColumn = Float(length) / Float(columns)
        func levels() -> [Float] { energy.map { sqrt($0 / samplesPerColumn) } }
        var lastUpdate = ContinuousClock.now
        var samples = [Float]()
        while let buffer = output.copyNextSampleBuffer() {
            try Task.checkCancellation()
            guard let block = buffer.dataBuffer, buffer.presentationTimeStamp.isNumeric else { throw failure }
            let bytes = CMBlockBufferGetDataLength(block)
            let count = bytes / MemoryLayout<Float>.stride
            guard bytes == buffer.numSamples * MemoryLayout<Float>.stride else { throw failure }
            guard count > 0 else { continue }
            if samples.count < count { samples = Array(repeating: 0, count: count) }
            guard CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: bytes, destination: &samples) == 0
            else { throw failure }

            // Timestamps keep leading silence and gaps in their original positions.
            let start = Int((buffer.presentationTimeStamp.seconds * Double(rate)).rounded())
            samples.withUnsafeBufferPointer { pcm in
                guard let base = pcm.baseAddress else { return }
                var position = max(0, start)
                while position < min(start + count, length) {
                    let column = position * columns / length
                    let boundary = ((column + 1) * length + columns - 1) / columns
                    let end = min(start + count, boundary)
                    var sum: Float = 0
                    vDSP_svesq(base + (position - start), 1, &sum, vDSP_Length(end - position))
                    energy[column] += sum
                    position = end
                }
            }
            if let progress, ContinuousClock.now - lastUpdate > .milliseconds(150) {
                await progress(levels())
                lastUpdate = .now
            }
        }
        guard reader.status == .completed else { throw reader.error ?? failure }
        return levels()
    }
}
