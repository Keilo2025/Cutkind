// SPDX-License-Identifier: GPL-3.0-or-later
import AVFoundation
import XCTest
@testable import Cutkind

final class RhythmTests: XCTestCase {
    private struct Fixture: Decodable {
        struct Layer: Decodable {
            let start, end, amount: Int
            let id: String
        }
        struct Text: Decodable {
            let start, end: Int
            let style, animation: String?
            let text: String
            var cue: CaptionCue { CaptionCue(start: start, frames: end - start, text: text) }
        }
        let sourceFrames, freezeAt, freezeFrames, duration, bpm, origin: Int
        let keys: [SpeedKey]
        let outputEnds, markers, captionFrames: [Int]
        let adjustment: Layer
        let title, caption: Text
        let captionAlpha: [CGFloat]

        var ramp: SpeedRamp {
            SpeedRamp(sourceStart: 0, sourceFrames: sourceFrames, keys: keys,
                      freeze: Freeze(frame: freezeAt, frames: freezeFrames))
        }

        func edit(_ clip: Clip) throws -> Timeline {
            var draft = Timeline(clips: [clip])
            draft.clips[0].frames = sourceFrames
            draft.clips[0].retime(ramp)
            draft.addBeats(at: origin, bpm: bpm)
            let format = try XCTUnwrap(Title.Style(rawValue: title.style ?? "")).format()
            draft.titles = [Title(cue: title.cue, format: format)]
            let effect = try XCTUnwrap(AdjustmentLayer.Effect(rawValue: adjustment.id))
            draft.adjustments = [AdjustmentLayer(start: adjustment.start, end: adjustment.end, effect: effect,
                                                 amount: adjustment.amount)]
            let animation = try XCTUnwrap(CaptionTrack.Animation(rawValue: caption.animation ?? ""))
            draft.setCaptions(CaptionTrack(cues: [caption.cue], animation: animation))
            try draft.validate()
            return draft
        }
    }

    private func fixture() throws -> Fixture {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "rhythm", withExtension: "json"))
        return try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: url))
    }

    func testSharedRampAndOverlays() throws {
        let f = try fixture()
        var draft = try f.edit(Clip(file: "a.mp4", sourceFrames: f.sourceFrames, hasAudio: true, frames: f.sourceFrames))
        XCTAssertEqual(f.ramp.spans.map { $0.output.upperBound }, f.outputEnds)
        XCTAssertEqual(draft.duration, f.duration)
        XCTAssertEqual(draft.version, 8)
        XCTAssertEqual(draft.markers, f.markers)
        draft.addBeats(at: f.origin, bpm: f.bpm)
        XCTAssertEqual(draft.markers, f.markers)
        let captions = try XCTUnwrap(draft.captions)
        XCTAssertEqual(f.captionFrames.map { captions.alpha(for: f.caption.cue, at: $0, duration: f.duration) }, f.captionAlpha)
        XCTAssertEqual(try JSONDecoder().decode(Timeline.self, from: JSONEncoder().encode(draft)), draft)
        let original = (0..<draft.duration).map { draft.clips[0].sourceFrame(at: $0) }
        for frame in 24..<39 { XCTAssertEqual(original[frame], f.freezeAt) }
        draft.extractAudio(0)
        draft.split(at: 30)
        try draft.validate()
        XCTAssertEqual(draft.clips.flatMap { clip in (0..<clip.frames).map { clip.sourceFrame(at: $0) } }, original)
        XCTAssertEqual(draft.audio?.first?.clip.frames, f.duration)
        draft.clips[0].retime(SpeedRamp(sourceStart: 0, sourceFrames: f.sourceFrames))
        XCTAssertEqual(draft.clips[0].frames, f.freezeAt)
        XCTAssertEqual(draft.audio?.first?.clip.ramp, f.ramp)
        draft.markers = [0, 4, 8, 30, 45]
        XCTAssertEqual(draft.nearestMarker(to: 6), 4)
        XCTAssertEqual(draft.nearestMarker(to: 29, split: true), 8)
        draft.toggleMarker(at: 8)
        XCTAssertEqual(draft.markers, [0, 4, 30, 45])
        draft.markers = [0, 4, 4]
        XCTAssertThrowsError(try draft.validate())
    }

    func testTrimmedSpeedAndInvalidInput() throws {
        let original = Clip(file: "a.mp4", sourceFrames: 70, hasAudio: true, first: 5, frames: 60)
        var draft = Timeline(clips: [original])
        var ramp = original.curve
        ramp.keys = [SpeedKey(frame: 5, speed: 25)]
        draft.clips[0].retime(ramp)
        XCTAssertEqual(draft.duration, 240)
        XCTAssertEqual(draft.clips[0].sourceFrame(at: 0), 5)
        XCTAssertEqual(draft.clips[0].sourceFrame(at: 239), 64)
        try draft.validate()
        draft.clips[0].retime(original.curve)
        XCTAssertEqual(draft.clips[0], original)
        XCTAssertEqual(draft.version, 1)
        ramp.freeze = Freeze(frame: 60, frames: 1)
        XCTAssertThrowsError(try ramp.validate(sourceLength: 70))
        ramp.freeze = nil
        ramp.keys.append(SpeedKey(frame: 5, speed: 300))
        XCTAssertThrowsError(try ramp.validate(sourceLength: 70))
        draft.adjustments = [AdjustmentLayer(start: 0, end: 20, amount: 101)]
        XCTAssertThrowsError(try draft.validate())
        var track = CaptionTrack()
        let cue = CaptionCue(start: 0, frames: 7, text: "Go")
        track.animation = .pop
        XCTAssertEqual(track.alpha(for: cue, at: 0, duration: 7), 0.3)
        track.animation = .fade
        XCTAssertEqual(track.alpha(for: cue, at: 0, duration: 2), 1)
        track.animation = CaptionTrack.Animation.none
        track.preset = .punch
        XCTAssertEqual(track.alpha(for: cue, at: 0, duration: 7), 1)
    }

    func testBeatGridRejectsOverflowWithoutChangingMarkers() {
        var draft = Timeline(clips: [Clip(file: "long.mp4", sourceFrames: 60_006, hasAudio: false, frames: 60_006)])
        draft.toggleMarker(at: 12)
        XCTAssertFalse(draft.addBeats(at: 0, bpm: 300))
        XCTAssertEqual(draft.markers, [12])
        XCTAssertTrue(draft.addBeats(at: 6, bpm: 300))
        XCTAssertEqual(draft.markers?.count, 10_000)
    }

    @MainActor
    func testSharedPreviewAndExport() async throws {
        let f = try fixture()
        let store = DraftStore(root: URL.temporaryDirectory.appending(path: UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: store.root) }
        try store.prepare()
        // Use the common cross-platform color and audio source when supplied.
        // The ordinary offline suite still renders the full edit on a fresh checkout.
        let shared = Bundle(for: Self.self).url(forResource: "rhythm-source", withExtension: "mp4")
        let swatch = shared != nil
        let source = shared ?? store.root.appending(path: "Sample.mp4")
        if !swatch { try await Sample.write(to: source) }
        let clip = try await Movie.importClip(from: source, into: store.media)
        let draft = try f.edit(clip)
        try store.save(draft)
        XCTAssertEqual(try store.read(), draft)
        let project = try await ProjectFile.prepare(draft, media: store.media)
        defer { project.discard() }
        let reopened = try await ProjectFile.read(project.url, into: store.media)
        XCTAssertEqual(reopened.clips.first?.ramp, f.ramp)
        XCTAssertEqual(reopened.titles, draft.titles)
        XCTAssertEqual(reopened.adjustments, draft.adjustments)
        let movie = try await Movie.build(reopened, media: store.media)
        let preview = AVAssetImageGenerator(asset: movie.composition)
        preview.videoComposition = movie.preview().videoComposition
        let output = store.root.appending(path: "Rhythm.mp4")
        try await movie.export(to: output)
        let attachment = XCTAttachment(contentsOfFile: output)
        attachment.name = swatch ? "SharedRhythm.mp4" : "SampleRhythm.mp4"
        attachment.lifetime = .keepAlways
        add(attachment)
        let asset = AVURLAsset(url: output)
        let tracks = try await asset.loadTracks(withMediaType: .video)
        let range = try await XCTUnwrap(tracks.first).load(.timeRange)
        XCTAssertEqual(range.duration, .frame(f.duration))
        let duration = try await asset.load(.duration)
        XCTAssertEqual(duration, .frame(f.duration))
        let exported = AVAssetImageGenerator(asset: asset)
        if swatch {
            let audio = try await asset.loadTracks(withMediaType: .audio)
            let soundRange = try await XCTUnwrap(audio.first).load(.timeRange)
            // AVAssetExportSession can round AAC metadata down one 600 Hz
            // movie tick at 44.1 kHz. Check decoded sound at every frame below.
            let tick = CMTime(value: 1, timescale: 600)
            XCTAssertLessThanOrEqual(CMTimeAbsoluteValue(soundRange.duration - .frame(f.duration)), tick)
            let live = try await Waveform.read(movie, frames: f.duration, columns: f.duration)
            let rendered = try await Waveform.read(asset: asset, frames: f.duration, columns: f.duration)
            let silent = try XCTUnwrap(f.ramp.spans.first(where: \.frozen)).output
            for levels in [live, rendered] {
                XCTAssertEqual(levels.count, f.duration)
                for (n, level) in levels.enumerated() {
                    if silent.contains(n) { XCTAssertLessThan(level, 0.01, "Hold frame \(n)") }
                    else { XCTAssertGreaterThan(level, 0.02, "Moving frame \(n)") }
                }
            }
        }
        var reference: [Int]?
        for generator in [preview, exported] {
            generator.requestedTimeToleranceBefore = .zero
            generator.requestedTimeToleranceAfter = .zero
            for n in [7, 8, 11, 12, 21, 22, 24, 37, 44, 45, 55] {
                let image = try await generator.image(at: .frame(n)).image
                XCTAssertEqual(image.width, 1080)
                XCTAssertEqual(image.height, 1920)
                guard swatch else { continue }
                let patch = try XCTUnwrap(image.cropping(to: CGRect(x: 940, y: 500, width: 48, height: 48)))
                let pixels = try XCTUnwrap(CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8,
                    bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
                pixels.draw(patch, in: CGRect(x: 0, y: 0, width: 1, height: 1))
                let data = try XCTUnwrap(pixels.data).assumingMemoryBound(to: UInt8.self)
                // The first preview frame sampled here is outside every overlay.
                // Use its actual decoded RGB at export size, including YUV conversion.
                if reference == nil {
                    XCTAssertLessThan(n, f.adjustment.start)
                    XCTAssertGreaterThan(data[0], 200)
                    reference = (0..<3).map { Int(data[$0]) }
                }
                let rgb = try XCTUnwrap(reference)
                let y = Int((0.2126 * Double(rgb[0]) + 0.7152 * Double(rgb[1]) + 0.0722 * Double(rgb[2])).rounded())
                let expected = (f.adjustment.start..<f.adjustment.end).contains(n) ? [y, y, y] : rgb
                for c in 0..<3 {
                    XCTAssertEqual(Int(data[c]), expected[c], accuracy: 20, "frame \(n), channel \(c)")
                }
            }
        }
    }
}
