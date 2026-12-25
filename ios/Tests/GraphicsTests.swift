// SPDX-License-Identifier: GPL-3.0-or-later
import AVFoundation
import XCTest
@testable import Cutkind

final class GraphicsTests: XCTestCase {
    struct Fixture: Decodable {
        let graphics: [Graphic]
        let sampleFrame: Int
        let expected: GraphicKey
        let activeFrames, emptyFrames: [Int]
    }

    private func fixture() throws -> Fixture {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "graphics", withExtension: "json"))
        return try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: url))
    }

    func testTimingAndValidation() throws {
        let data = try fixture()
        try data.graphics.validateGraphics()
        var graphic = try XCTUnwrap(data.graphics.graphic(at: data.sampleFrame))
        XCTAssertEqual(graphic.at(data.sampleFrame - graphic.start), data.expected)
        XCTAssertEqual(graphic.at(19).x, 10)
        for f in data.emptyFrames { XCTAssertNil(data.graphics.graphic(at: f)) }
        XCTAssertThrowsError(try [graphic, graphic].validateGraphics())
        graphic.put(data.expected)
        XCTAssertEqual(graphic.keys.map(\.frame), [0, 5, 10])
        graphic.frames = 10
        XCTAssertThrowsError(try [graphic].validateGraphics())
        var draft = Timeline()
        draft.graphics = data.graphics
        XCTAssertEqual(draft.version, 9)
        draft.graphics = nil
        XCTAssertEqual(draft.version, 1)
    }

    func testGraphicExport() async throws {
        let store = DraftStore(root: URL.temporaryDirectory.appending(path: UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: store.root) }
        try store.prepare()
        let source = store.root.appending(path: "Sample.mp4")
        if let supplied = Bundle(for: Self.self).url(forResource: "graphics-source", withExtension: "mp4") {
            try FileManager.default.copyItem(at: supplied, to: source)
        } else {
            try await Sample.write(to: source)
        }
        var clip = try await Movie.importClip(from: source, into: store.media)
        clip.frames = 30
        let fixture = try fixture()
        var draft = Timeline(clips: [clip])
        draft.graphics = fixture.graphics
        try store.save(draft)
        XCTAssertEqual(try store.read(), draft)
        let project = try await ProjectFile.prepare(draft, media: store.media)
        defer { project.discard() }
        let restored = try await ProjectFile.read(project.url, into: store.media)
        XCTAssertEqual(restored.graphics, fixture.graphics)
        let movie = try await Movie.build(restored, media: store.media)
        let preview = AVAssetImageGenerator(asset: movie.composition)
        preview.videoComposition = movie.preview().videoComposition
        let output = store.root.appending(path: "Graphics.mp4")
        try await movie.export(to: output)
        let attachment = XCTAttachment(contentsOfFile: output)
        attachment.lifetime = .keepAlways
        add(attachment)
        for generator in [preview, AVAssetImageGenerator(asset: AVURLAsset(url: output))] {
            generator.requestedTimeToleranceBefore = .zero
            generator.requestedTimeToleranceAfter = .zero
            for f in fixture.activeFrames + fixture.emptyFrames {
                let image = try await generator.image(at: .frame(f)).image
                XCTAssertEqual(image.width, 1080)
                let pixels = try XCTUnwrap(CGContext(data: nil, width: 360, height: 640, bitsPerComponent: 8,
                    bytesPerRow: 1440, space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
                pixels.draw(image, in: CGRect(x: 0, y: 0, width: 360, height: 640))
                let bytes = try XCTUnwrap(pixels.data).assumingMemoryBound(to: UInt8.self)
                var green = 0
                // The first row in the bitmap is the top of the rendered image.
                for i in stride(from: 360 * 320 * 4, to: 360 * 640 * 4, by: 4) {
                    if bytes[i+1] > 150 && bytes[i] < 110 && bytes[i+2] < 120 { green += 1 }
                }
                XCTAssertEqual(green > 35, fixture.activeFrames.contains(f), "Frame \(f), green \(green)")
            }
        }
    }
}
