// SPDX-License-Identifier: GPL-3.0-or-later
import AVFoundation
import XCTest
@testable import Cutkind

final class AudioTests: XCTestCase {
    private func clip() -> Clip { Clip(file: "a.mp4", sourceFrames: 120, hasAudio: true, frames: 90) }

    func testEditBoundaries() throws {
        var edit = Timeline(clips: [clip(), clip(), clip()])
        edit.clips[1].incoming = AudioJoin(style: .equalPower, frames: 15)
        edit.clips[2].incoming = AudioJoin(style: .smooth, frames: 30)
        edit.clips[1].sound = ClipSound(fadeIn: 9, fadeOut: 12, effect: .room)
        try edit.validate()
        XCTAssertEqual(edit.duration, 225)
        XCTAssertEqual(edit.start(1), 75)
        XCTAssertEqual(edit.start(2), 135)
        XCTAssertEqual(edit.index(at: 74), 0)
        XCTAssertEqual(edit.index(at: 75), 1)
        edit.split(at: 82)
        XCTAssertEqual(edit.clips.count, 3)
        edit.split(at: 100)
        try edit.validate()
        XCTAssertEqual(edit.duration, 225)
        XCTAssertEqual(edit.clips[1].sound?.fadeOut, 0)
        XCTAssertEqual(edit.clips[2].sound?.fadeIn, 0)
        XCTAssertNil(edit.clips[2].incoming)
        XCTAssertEqual(edit.clips[2].sound?.fadeOut, 12)
        XCTAssertEqual(edit.clips[2].sound?.effect, .room)
        var shorter = edit.clips[2]
        shorter.frames = 8
        edit.trim(2, to: shorter)
        XCTAssertEqual(edit.clips[2].sound?.fadeOut, 8)
        XCTAssertEqual(edit.clips[3].overlap, 7)
        try edit.validate()
        edit.remove(2)
        XCTAssertNil(edit.clips[2].incoming)
        edit.swapNeighbors(0, 1)
        XCTAssertTrue(edit.clips.allSatisfy { $0.incoming == nil })
        edit.clips[0].sound?.fadeOut = -1
        XCTAssertThrowsError(try edit.validate())
        edit.clips[0].sound = nil
        edit.clips[1].incoming = AudioJoin(style: .linear, frames: 90)
        XCTAssertThrowsError(try edit.validate())
    }

    // A fixed-amplitude PCM calibration signal allows decoded AAC level checks
    // without relying on the simulator's playback device or a bundled movie.
    private func calibration(_ folder: URL) async throws -> URL {
        let video = folder.appending(path: "video.mp4")
        let audio = folder.appending(path: "levels.caf")
        try await Sample.write(to: video)
        do {
            let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 1))
            let file = try AVAudioFile(forWriting: audio, settings: format.settings)
            let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 48000 * 6))
            buffer.frameLength = buffer.frameCapacity
            let channel = try XCTUnwrap(buffer.floatChannelData)[0]
            for i in 0..<Int(buffer.frameLength) {
                channel[i] = i % 48 < 24 ? 0.1 : -0.1
            }
            try file.write(from: buffer)
        }
        let composition = AVMutableComposition()
        for (url, type) in [(video, AVMediaType.video), (audio, AVMediaType.audio)] {
            let asset = AVURLAsset(url: url)
            let sources = try await asset.loadTracks(withMediaType: type)
            let track = try XCTUnwrap(composition.addMutableTrack(withMediaType: type,
                                                                  preferredTrackID: kCMPersistentTrackID_Invalid))
            try track.insertTimeRange(CMTimeRange(start: .zero, duration: .frame(180)),
                                      of: XCTUnwrap(sources.first), at: .zero)
        }
        let output = folder.appending(path: "source.mp4")
        let export = try XCTUnwrap(AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetHighestQuality))
        try await export.export(to: output, as: .mp4)
        return output
    }

    func testRenderedAudio() async throws {
        let store = DraftStore(root: URL.temporaryDirectory.appending(path: UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: store.root) }
        try store.prepare()
        let source = try await calibration(store.root)
        let original = try await Movie.importClip(from: source, into: store.media)
        var first = original
        first.frames = 60
        first.first = 12
        first.sound = ClipSound(volume: 80, fadeIn: 15, effect: .slapback)
        var second = original
        second.id = UUID()
        second.first = 86
        second.frames = 60
        second.incoming = AudioJoin(style: .dip, frames: 18)
        second.sound = ClipSound(fadeOut: 15, effect: .tremolo, amount: 75)
        let draft = Timeline(clips: [first, second])
        try store.save(draft)
        let restored = try store.read()
        XCTAssertEqual(restored, draft)
        let movie = try await Movie.build(restored, media: store.media)
        await MainActor.run { XCTAssertNotNil(movie.preview().audioMix) }
        // One bar per frame makes it possible to check the waveform at the same
        // fades, dip and tremolo positions as the decoded export below.
        let bars = try await Waveform.read(movie, frames: draft.duration, columns: draft.duration)
        guard bars.count == 102 else { return XCTFail("Wrong waveform length: \(bars.count)") }
        XCTAssertGreaterThan(bars[30], 0.03)
        XCTAssertLessThan(bars[0], bars[30] * 0.2)
        XCTAssertLessThan(bars[51], bars[30] * 0.25)
        XCTAssertGreaterThan(bars[72], bars[75] * 1.6)
        XCTAssertLessThan(bars[101], bars[30] * 0.2)

        var muted = restored
        muted.clips[0].muted = true
        let quietStart = try await Movie.build(muted, media: store.media)
        let quietBars = try await Waveform.read(quietStart, frames: muted.duration, columns: 51)
        XCTAssertEqual(quietBars.count, 51)
        XCTAssertTrue(quietBars.prefix(20).allSatisfy { $0 == 0 })
        XCTAssertTrue(quietBars.suffix(20).contains { $0 > 0 })

        let output = store.root.appending(path: "Sound.mp4")
        try await movie.export(to: output)
        let attachment = XCTAttachment(contentsOfFile: output)
        attachment.lifetime = .keepAlways
        add(attachment)
        let file = AVURLAsset(url: output)
        let duration = try await file.load(.duration)
        XCTAssertEqual(duration.seconds, 3.4, accuracy: 0.01)
        let tracks = try await file.loadTracks(withMediaType: .audio)
        let reader = try AVAssetReader(asset: file)
        let samples = AVAssetReaderTrackOutput(track: try XCTUnwrap(tracks.first),
            outputSettings: [AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 32,
                             AVLinearPCMIsFloatKey: true, AVLinearPCMIsNonInterleaved: false,
                             AVSampleRateKey: 48000, AVNumberOfChannelsKey: 1])
        reader.add(samples)
        XCTAssertTrue(reader.startReading())
        var data: [Float] = []
        while let sample = samples.copyNextSampleBuffer() {
            let block = try XCTUnwrap(sample.dataBuffer)
            let bytes = CMBlockBufferGetDataLength(block)
            var part = [Float](repeating: 0, count: bytes / 4)
            XCTAssertEqual(CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: bytes, destination: &part), 0)
            data += part
        }
        XCTAssertEqual(reader.status, .completed)
        // AAC priming and the final partial packet may trim the decoded edge.
        XCTAssertEqual(data.count, 102 * 1600, accuracy: 1024)
        guard data.count > 101 * 1600 else { return }
        func level(_ frame: Int) -> Float {
            let part = data[(frame * 1600)..<min(data.count, (frame + 1) * 1600)]
            return part.reduce(0) { $0 + abs($1) } / Float(part.count)
        }
        let full = level(30)
        XCTAssertGreaterThan(full, 0.03)
        XCTAssertLessThan(level(0), full * 0.2)
        XCTAssertLessThan(level(51), full * 0.25)
        XCTAssertGreaterThan(level(72), level(75) * 1.6)
        XCTAssertLessThan(level(101), full * 0.2)
    }
}
