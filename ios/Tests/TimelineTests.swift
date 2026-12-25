// SPDX-License-Identifier: GPL-3.0-or-later
import XCTest
import AVFoundation
@testable import Cutkind

final class TimelineTests: XCTestCase {
    private let clip = Clip(file: "media.mov", sourceFrames: 100, hasAudio: true, first: 10, frames: 75)

    func testSplitPreservesTrimAndFrameBoundaries() {
        var draft = Timeline(clips: [clip])
        draft.split(at: 0)
        draft.split(at: 75)
        XCTAssertEqual(draft.clips, [clip])
        draft.split(at: 55)
        XCTAssertEqual(draft.duration, 75)
        XCTAssertEqual(draft.clips.map(\.first), [10, 65])
        XCTAssertEqual(draft.clips.map(\.frames), [55, 20])
        XCTAssertNotEqual(draft.clips[0].id, draft.clips[1].id)
        XCTAssertEqual(draft.index(at: 54), 0)
        XCTAssertEqual(draft.index(at: 55), 1)
        XCTAssertEqual(draft.start(1), 55)
        draft.split(at: 55)
        XCTAssertEqual(draft.clips.count, 2)
    }

    func testInvalidSavePreservesExistingDraft() throws {
        let store = DraftStore(root: URL.temporaryDirectory.appending(path: UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: store.root) }
        try store.prepare()
        let saved = Timeline(vertical: false, clips: [clip])
        try store.save(saved)
        var bad = saved
        bad.clips[0].first = 99
        XCTAssertThrowsError(try store.save(bad))
        bad.clips = [clip, clip]
        XCTAssertThrowsError(try store.save(bad))
        bad.clips = [Clip(file: "../unsafe.mov", sourceFrames: 3, hasAudio: false, frames: 1)]
        XCTAssertThrowsError(try store.save(bad))
        XCTAssertEqual(try store.read(), saved)
    }

    func testProjectIncludesOnlyUsedSourcesAndSurvivesDraftCleanup() async throws {
        let store = DraftStore(root: URL.temporaryDirectory.appending(path: UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: store.root) }
        try store.prepare()
        let first = UUID().uuidString + ".mov"
        let second = UUID().uuidString + ".mp4"
        let source = Data(repeating: 42, count: 2 * 1024 * 1024 + 1)
        try source.write(to: store.media.appending(path: first))
        try Data([1, 2, 3]).write(to: store.media.appending(path: second))
        try source.write(to: store.media.appending(path: UUID().uuidString + ".mov"))
        var draft = Timeline(vertical: false, clips: [clip])
        draft.clips[0].file = first
        draft.clips[0].framing = Framing(zoom: 1.5, x: 0.2)
        draft.clips[0].sound = ClipSound(volume: 50, fadeIn: 3, effect: .echo)
        draft.split(at: 30)
        draft.clips.insert(Clip(file: second, sourceFrames: 20, hasAudio: true, frames: 18,
                               incoming: AudioJoin(style: .smooth, frames: 4)), at: 1)
        let project = try await ProjectFile.prepare(draft, media: store.media)
        defer { project.discard() }
        XCTAssertEqual(project.url.pathExtension, "cutkindios")
        let size = try XCTUnwrap(project.url.resourceValues(forKeys: [.fileSizeKey]).fileSize)
        XCTAssertLessThan(size, source.count + 4096)

        try store.save(Timeline())
        try store.collectUnusedMedia(keeping: store.read())
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: store.media.path).isEmpty)
        let restored = try await ProjectFile.read(project.url, into: store.media)
        let names = restored.clips.map(\.file)
        XCTAssertEqual(names[0], names[2])
        XCTAssertNotEqual(names[0], first)
        XCTAssertEqual(try Data(contentsOf: store.media.appending(path: names[0])), source)
        XCTAssertEqual(try Data(contentsOf: store.media.appending(path: names[1])), Data([1, 2, 3]))
        for i in draft.clips.indices { draft.clips[i].file = names[i] }
        XCTAssertEqual(restored, draft)
        try store.save(restored)
        XCTAssertEqual(try store.read(), restored)
    }

    func testFailedProjectReadPreservesDraftAndRemovesPartialCopies() async throws {
        let store = DraftStore(root: URL.temporaryDirectory.appending(path: UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: store.root) }
        try store.prepare()
        let draft = Timeline(clips: [clip])
        try store.save(draft)
        let video = store.media.appending(path: clip.file)
        let bytes = Data([1, 2, 3, 4])
        try bytes.write(to: video)
        let project = try await ProjectFile.prepare(draft, media: store.media)
        defer { project.discard() }
        let archive = try Data(contentsOf: project.url)
        for bad in [archive.dropLast(), archive + Data([1]), Data("{}".utf8)] {
            try bad.write(to: project.url)
            do {
                _ = try await ProjectFile.read(project.url, into: store.media)
                XCTFail("A damaged or unsupported project must not open")
            } catch is EditError {}
            XCTAssertEqual(try store.read(), draft)
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: store.media.path), [clip.file])
            XCTAssertEqual(try Data(contentsOf: video), bytes)
        }
    }

    func testPortraitRotationAndLetterboxing() {
        let size = CGSize(width: 1920, height: 1080)
        let canvas = CGSize(width: 1080, height: 1920)
        let bounds = CGRect(origin: .zero, size: size)
        let quarterTurn = CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: 0, ty: 0)
        let rotation = Movie.placement(size: size, rotation: quarterTurn, canvas: canvas, fill: false)
        XCTAssertEqual(bounds.applying(rotation), CGRect(origin: .zero, size: canvas))
        let fit = Movie.placement(size: size, rotation: .identity, canvas: canvas, fill: false)
        XCTAssertEqual(bounds.applying(fit).width, 1080, accuracy: 0.01)
        XCTAssertEqual(bounds.applying(fit).midY, 960, accuracy: 0.01)
        let fill = Movie.placement(size: size, rotation: .identity, canvas: canvas, fill: true)
        XCTAssertEqual(bounds.applying(fill).height, 1920, accuracy: 0.01)
        XCTAssertEqual(bounds.applying(fill).midX, 540, accuracy: 0.01)
    }

    func testPinchAnchorAndDragOnRotatedFill() {
        let canvas = CGSize(width: 400, height: 225)
        let source = CGSize(width: 1080, height: 1920)
        let anchor = CGPoint(x: 110, y: 80)
        var framing = Framing()
        let before = framing.rect(source: source, canvas: canvas, fill: true)
        framing.adjust(source: source, canvas: canvas, fill: true, scale: 2, anchor: anchor)
        framing.adjust(source: source, canvas: canvas, fill: true, translation: CGPoint(x: 35, y: -17))
        let after = framing.rect(source: source, canvas: canvas, fill: true)
        XCTAssertEqual(after.minX + (anchor.x - before.minX) * 2, anchor.x + 35, accuracy: 0.001)
        XCTAssertEqual(after.minY + (anchor.y - before.minY) * 2, anchor.y - 17, accuracy: 0.001)
        let raw = CGSize(width: 1920, height: 1080)
        let rotation = CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: 0, ty: 0)
        let matrix = Movie.placement(size: raw, rotation: rotation, canvas: CGSize(width: 1920, height: 1080),
                                     fill: true, framing: framing)
        let exported = CGRect(origin: .zero, size: raw).applying(matrix)
        XCTAssertEqual(exported.minX, after.minX * 4.8, accuracy: 0.001)
        XCTAssertEqual(exported.minY, after.minY * 4.8, accuracy: 0.001)
        XCTAssertEqual(exported.width, after.width * 4.8, accuracy: 0.001)
        framing.adjust(source: source, canvas: canvas, fill: true, scale: 0.01, anchor: anchor)
        XCTAssertEqual(framing.zoom, Framing.zoomRange.lowerBound)
        framing.adjust(source: source, canvas: canvas, fill: true, scale: 100, anchor: anchor)
        XCTAssertEqual(framing.zoom, Framing.zoomRange.upperBound)
        framing.adjust(source: source, canvas: canvas, fill: true, translation: CGPoint(x: 1e6, y: -1e6))
        XCTAssertTrue(framing.rect(source: source, canvas: canvas, fill: true).intersects(CGRect(origin: .zero, size: canvas)))
    }

    func testFramingDraftCompatibilityAndSplit() throws {
        let old = try JSONEncoder().encode(Timeline(clips: [clip]))
        XCTAssertFalse(String(decoding: old, as: UTF8.self).contains("framing"))
        var draft = try JSONDecoder().decode(Timeline.self, from: old)
        XCTAssertNil(draft.clips[0].framing)
        let framing = Framing(zoom: 0.75, x: 0.25, y: -0.1)
        draft.clips[0].framing = framing
        draft.split(at: 30)
        XCTAssertEqual(draft.clips[1].framing, framing)
        draft.clips[0].framing = nil
        XCTAssertEqual(draft.clips[1].framing, framing)
        try draft.validate()
        draft.clips[1].framing?.zoom = 0
        XCTAssertThrowsError(try draft.validate())
        draft.clips[1].framing = Framing(x: .infinity)
        XCTAssertThrowsError(try draft.validate())
    }

    func testLandscapeReframingExport() async throws {
        let store = DraftStore(root: URL.temporaryDirectory.appending(path: UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: store.root) }
        try store.prepare()
        let source = store.root.appending(path: "Sample.mp4")
        try await Sample.write(to: source)
        var clip = try await Movie.importClip(from: source, into: store.media)
        clip.frames = 30
        clip.fill = true
        var draft = Timeline(vertical: false, clips: [clip])
        draft.split(at: 15)
        draft.clips[0].framing = Framing(zoom: 0.75, x: 0.2, y: 0.12)
        try store.save(draft)
        let restored = try store.read()
        XCTAssertEqual(restored, draft)
        let movie = try await Movie.build(restored, media: store.media)
        let output = store.root.appending(path: "Reframed.mp4")
        try await movie.export(to: output)
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: output))
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        let first = try await generator.image(at: .frame(5)).image
        let second = try await generator.image(at: .frame(20)).image
        XCTAssertEqual(first.width, 1920)
        XCTAssertEqual(first.height, 1080)
        func red(_ image: CGImage, x: Int) throws -> UInt8 {
            let patch = try XCTUnwrap(image.cropping(to: CGRect(x: x, y: 300, width: 12, height: 12)))
            let pixel = try XCTUnwrap(CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8,
                                                 bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
                                                 bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            pixel.draw(patch, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            return try XCTUnwrap(pixel.data).load(as: UInt8.self)
        }
        // The first picture starts at x = (0.125 + 0.2) * 1920 = 624.
        XCTAssertLessThan(try red(first, x: 590), 20)
        XCTAssertGreaterThan(try red(first, x: 660), 45)
        XCTAssertGreaterThan(try red(second, x: 590), 45)
        let attachment = XCTAttachment(contentsOfFile: output)
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testOfflineMovieRoundTrip() async throws {
        let store = DraftStore(root: URL.temporaryDirectory.appending(path: UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: store.root) }
        try store.prepare()
        let source = store.root.appending(path: "Sample.mp4")
        try await Sample.write(to: source)
        let clip = try await Movie.importClip(from: source, into: store.media)
        XCTAssertEqual(clip.frames, 180)
        XCTAssertFalse(clip.hasAudio)
        try FileManager.default.removeItem(at: source)
        var draft = Timeline(clips: [clip])
        draft.split(at: 90)
        draft.clips.swapAt(0, 1)
        draft.clips[0].frames -= 30
        draft.clips[1].first = 15
        draft.clips[1].frames -= 15
        try store.save(draft)
        let restored = try store.read()
        XCTAssertEqual(restored, draft)
        let project = try await ProjectFile.prepare(restored, media: store.media)
        defer { project.discard() }
        try store.save(Timeline())
        try store.collectUnusedMedia(keeping: store.read())
        let reopened = try await ProjectFile.read(project.url, into: store.media)
        let movie = try await Movie.build(reopened, media: store.media)
        let output = store.root.appending(path: "Portrait.mp4")
        try await movie.export(to: output)
        let file = AVURLAsset(url: output)
        let tracks = try await file.loadTracks(withMediaType: .video)
        let video = try XCTUnwrap(tracks.first)
        let (size, fps, formats) = try await video.load(.naturalSize, .nominalFrameRate, .formatDescriptions)
        let duration = try await file.load(.duration)
        XCTAssertEqual(size, CGSize(width: 1080, height: 1920))
        XCTAssertEqual(fps, 30, accuracy: 0.01)
        XCTAssertEqual(duration.seconds, 4.5, accuracy: 0.01)
        XCTAssertEqual(formats.first?.mediaSubType.rawValue, kCMVideoCodecType_H264)
        let attachment = XCTAttachment(contentsOfFile: output)
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
