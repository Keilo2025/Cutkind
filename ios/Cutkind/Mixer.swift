// SPDX-License-Identifier: GPL-3.0-or-later
import Accelerate
import AVFoundation

struct VolumeKey: Codable, Equatable {
    var frame: Int
    var volume: Int
}

struct TrackMix: Codable, Equatable {
    enum Bus: String, Codable, CaseIterable { case direct, dialogue, music, effects }
    var bus: Bus = .direct
    var volume = 100
    var fadeIn = 0
    var fadeOut = 0
    var noise = 0
    var speech = false
    var keys: [VolumeKey] = []

    func validate() throws {
        guard (0...100).contains(volume), (0...100).contains(noise), (0...300).contains(fadeIn),
              (0...300).contains(fadeOut), keys.count <= 5000,
              keys.allSatisfy({ (0..<Timeline.limit).contains($0.frame) && (0...100).contains($0.volume) }),
              zip(keys, keys.dropFirst()).allSatisfy({ $0.frame < $1.frame })
        else { throw EditError("Invalid audio track settings.") }
    }

    func automation(_ frame: Int) -> Double {
        guard let first = keys.first, let last = keys.last else { return 100 }
        if frame <= first.frame { return Double(first.volume) }
        if frame >= last.frame { return Double(last.volume) }
        var lo = 0, hi = keys.count - 1
        while hi - lo > 1 {
            let mid = (lo + hi) / 2
            if keys[mid].frame <= frame { lo = mid } else { hi = mid }
        }
        let a = keys[lo], b = keys[hi]
        return Double(a.volume) + Double(b.volume - a.volume) * Double(frame - a.frame) / Double(b.frame - a.frame)
    }

    func gain(_ frame: Int, first: Int, end: Int) -> Double {
        let rise = fadeIn > 0 ? Double(frame - first) / Double(fadeIn) : 1
        let fall = fadeOut > 0 ? Double(end - frame) / Double(fadeOut) : 1
        return Double(volume) * automation(frame) / 10000 * max(0, min(1, rise, fall))
    }

    func cleanup(_ levels: [Float]) -> [Float] {
        var result = [Float](repeating: 1, count: levels.count + 1)
        var envelope: Float = 0
        let reduction = Float(max(noise, speech ? 60 : 0)) / 100
        for i in levels.indices {
            envelope = max(envelope * 0.84, levels[i], i + 1 < levels.count ? levels[i + 1] : 0)
            let open = min(1, max(0, (envelope - 0.003) / 0.013))
            let compression: Float = speech && envelope > 0.125 ? sqrt(0.125 / envelope) : 1
            result[i] = (1 - reduction * (1 - open)) * compression
        }
        if !levels.isEmpty { result[levels.count] = result[levels.count - 1] }
        return result
    }
}

struct Mixer: Codable, Equatable {
    var dialogue = 100
    var music = 100
    var effects = 100
    var duck = 0
    // V1 is 0. Positioned audio A1...A256 uses lane + 1.
    var tracks: [Int: TrackMix] = [:]

    func validate() throws {
        guard [music, dialogue, effects, duck].allSatisfy({ (0...100).contains($0) }),
              tracks.keys.allSatisfy({ (0...256).contains($0) })
        else { throw EditError("Invalid mixer settings.") }
        for track in tracks.values { try track.validate() }
    }

    func level(_ bus: TrackMix.Bus) -> Int {
        switch bus {
        case .direct: 100
        case .dialogue: dialogue
        case .music: music
        case .effects: effects
        }
    }

    static func markDialogue(_ activity: inout [Float], at frame: Int) {
        for i in max(0, frame - 3)...min(activity.count - 1, frame + 10) {
            let strength = i < frame ? 1 - Float(frame - i) / 3 : 1 - Float(max(0, i - frame - 1)) / 9
            activity[i] = max(activity[i], strength)
        }
    }

    func curves(_ draft: Timeline, read: (Clip, Int) throws -> [Float]) throws -> [UUID: [Float]] {
        var lanes: [Int: [(clip: Clip, start: Int)]] = [:]
        var cursor = 0
        for (i, clip) in draft.clips.enumerated() {
            if clip.hasAudio { lanes[0, default: []].append((clip, cursor)) }
            cursor += draft.pictureFrames(i)
        }
        for item in draft.audio ?? [] { lanes[item.lane + 1, default: []].append((item.clip, item.start)) }
        var result: [UUID: [Float]] = [:]
        var activity = [Float](repeating: 0, count: duck > 0 ? draft.duration + 1 : 0)
        // Resolve dialogue first, so music is independent of track and decoder order.
        for id in tracks.keys.sorted(by: { tracks[$0]?.bus == .dialogue && tracks[$1]?.bus != .dialogue }) {
            guard let track = tracks[id], let items = lanes[id],
                  let first = items.map(\.start).min(), let end = items.map({ $0.start + $0.clip.frames }).max()
            else { continue }
            let detect = duck > 0 && track.bus == .dialogue && dialogue > 0
            let clean = track.noise > 0 || track.speech
            for (clip, start) in items where !clip.muted {
                try Task.checkCancellation()
                let sound = clip.sound ?? ClipSound()
                let levels = try clean || detect ? read(clip, start) : []
                var gains = clean ? track.cleanup(levels) : [Float](repeating: 1, count: clip.frames + 1)
                let busGain = Double(level(track.bus)) / 100
                for i in 0...clip.frames {
                    let frame = start + i
                    gains[i] *= Float(track.gain(frame, first: first, end: end) * busGain)
                    if detect && i < clip.frames {
                        let up = sound.fadeIn == 0 ? 1 : (Float(i) + 0.5) / Float(sound.fadeIn)
                        let down = sound.fadeOut == 0 ? 1 : (Float(clip.frames - i) - 0.5) / Float(sound.fadeOut)
                        if levels[i] * gains[i] * Float(sound.volume) / 100 * min(1, up, down) >= 0.016 {
                            Self.markDialogue(&activity, at: frame)
                        }
                    } else if duck > 0 && track.bus == .music {
                        gains[i] *= 1 - activity[frame] * Float(duck) / 100
                    }
                }
                result[clip.id] = gains
            }
        }
        return result
    }

    // Read only the dry composition lane during this cut. Its timestamps
    // already include source trims, speed edits and gaps.
    static func analyse(_ composition: AVComposition, track: AVAssetTrack, start: Int, frames: Int) throws -> [Float] {
        let rate = 48000, step = 48000 / Timeline.fps
        let reader = try AVAssetReader(asset: composition)
        reader.timeRange = CMTimeRange(start: .frame(start), duration: .frame(frames))
        let output = AVAssetReaderAudioMixOutput(audioTracks: [track], audioSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsNonInterleaved: false, AVSampleRateKey: rate, AVNumberOfChannelsKey: 2
        ])
        let failure = EditError("Couldn’t analyse the audio track.")
        guard reader.canAdd(output) else { throw failure }
        reader.add(output)
        guard reader.startReading() else { throw reader.error ?? failure }
        defer { if reader.status == .reading { reader.cancelReading() } }
        var energy = [Float](repeating: 0, count: frames)
        var pcm = [Float]()
        while let buffer = output.copyNextSampleBuffer() {
            try Task.checkCancellation()
            guard let block = buffer.dataBuffer, buffer.presentationTimeStamp.isNumeric else { throw failure }
            let bytes = CMBlockBufferGetDataLength(block)
            let count = buffer.numSamples
            guard bytes == count * 2 * MemoryLayout<Float>.stride else { throw failure }
            if pcm.count < count * 2 { pcm = [Float](repeating: 0, count: count * 2) }
            guard CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: bytes, destination: &pcm) == 0
            else { throw failure }
            let offset = Int((buffer.presentationTimeStamp.seconds * Double(rate)).rounded()) - start * step
            pcm.withUnsafeBufferPointer { samples in
                guard let base = samples.baseAddress else { return }
                var pos = max(0, offset)
                while pos < min(offset + count, frames * step) {
                    let frame = pos / step
                    let stop = min((frame + 1) * step, offset + count)
                    var sum: Float = 0
                    vDSP_svesq(base + (pos - offset) * 2, 1, &sum, vDSP_Length((stop - pos) * 2))
                    energy[frame] += sum
                    pos = stop
                }
            }
        }
        guard reader.status == .completed else { throw reader.error ?? failure }
        return energy.map { sqrt($0 / Float(step * 2)) }
    }
}
