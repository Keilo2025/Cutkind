// SPDX-License-Identifier: GPL-3.0-or-later
import AVFoundation
import XCTest
@testable import Cutkind

final class CaptionTests: XCTestCase {
    private func fixture() throws -> CaptionTrack {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "captions", withExtension: "json"))
        return try JSONDecoder().decode(CaptionTrack.self, from: Data(contentsOf: url))
    }

    func testCaptionTimingAndValidation() throws {
        var track = try fixture()
        try track.validate()
        XCTAssertNil(track.cue(at: 4))
        XCTAssertEqual(track.cue(at: 5)?.text, "Hello")
        XCTAssertEqual(track.cue(at: 15)?.text, "Next")
        XCTAssertNil(track.cue(at: 25))
        XCTAssertEqual(track.newCue(at: 1, duration: 30)?.frames, 4)
        XCTAssertNil(track.newCue(at: 12, duration: 30))
        track.format.size = 210
        XCTAssertThrowsError(try track.validate())
        track.format.size = 120
        track.format.textColor = "red"
        XCTAssertThrowsError(try track.validate())
        track.format.textColor = ""
        track.cues[1].start = 12
        XCTAssertThrowsError(try track.validate())
    }

    func testCaptionedProjectAndBurnIn() async throws {
        let store = DraftStore(root: URL.temporaryDirectory.appending(path: UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: store.root) }
        try store.prepare()
        let source = store.root.appending(path: "Sample.mp4")
        try await Sample.write(to: source)
        var clip = try await Movie.importClip(from: source, into: store.media)
        clip.frames = 30
        var draft = Timeline(clips: [clip])
        XCTAssertNil(draft.captions)
        let track = try fixture()
        draft.setCaptions(track)
        draft.split(at: 12)
        try store.save(draft)
        XCTAssertEqual(try store.read(), draft)
        let project = try await ProjectFile.prepare(draft, media: store.media)
        defer { project.discard() }
        let restored = try await ProjectFile.read(project.url, into: store.media)
        XCTAssertEqual(restored.captions, track)
        let movie = try await Movie.build(restored, media: store.media)
        let preview = AVAssetImageGenerator(asset: movie.composition)
        preview.videoComposition = movie.preview().videoComposition
        let output = store.root.appending(path: "Captioned.mp4")
        try await movie.export(to: output)
        let exported = AVAssetImageGenerator(asset: AVURLAsset(url: output))
        for generator in [preview, exported] {
            generator.requestedTimeToleranceBefore = .zero
            generator.requestedTimeToleranceAfter = .zero
            for frame in [4, 5, 13, 15, 25] {
                let image = try await generator.image(at: .frame(frame)).image
                XCTAssertEqual(image.width, 1080)
                let patch = try XCTUnwrap(image.cropping(to: CGRect(x: 80, y: 230, width: 350, height: 180)))
                let pixels = try XCTUnwrap(CGContext(data: nil, width: 350, height: 180, bitsPerComponent: 8,
                    bytesPerRow: 1400, space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
                pixels.draw(patch, in: CGRect(x: 0, y: 0, width: 350, height: 180))
                let data = try XCTUnwrap(pixels.data).assumingMemoryBound(to: UInt8.self)
                var green = 0, red = 0
                for i in stride(from: 0, to: 350 * 180 * 4, by: 4) {
                    if data[i+1] > 160 && data[i] < 100 && data[i+2] < 110 { green += 1 }
                    if data[i] > 190 && data[i+1] < 65 && data[i+2] < 65 { red += 1 }
                }
                XCTAssertEqual(green > 300, (5..<25).contains(frame), "Frame \(frame), green \(green)")
                XCTAssertLessThan(red, 100)
            }
        }
    }
}
