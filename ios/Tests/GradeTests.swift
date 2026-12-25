// SPDX-License-Identifier: GPL-3.0-or-later
import AVFoundation
import XCTest
@testable import Cutkind

final class GradeTests: XCTestCase {
    struct Fixture: Decodable {
        var grade: Grade
        let cube: String
        let input, inside, outside: [Int]
        let fps, frames, tolerance: Int
    }

    private func fixture() throws -> Fixture {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "grade", withExtension: "json"))
        var f = try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: url))
        f.grade.lut = try ColorCube.parse(Data(f.cube.utf8), name: "swap.cube")
        return f
    }

    func testGrade() throws {
        let f = try fixture()
        XCTAssertEqual(f.fps, Timeline.fps)
        XCTAssertThrowsError(try ColorCube.parse(Data((f.cube + "0 0 0").utf8), name: "bad.cube"))
        XCTAssertThrowsError(try ColorCube.parse(Data("LUT_3D_SIZE 10000".utf8), name: "bad.cube"))
        var draft = Timeline(clips: [Clip(file: "video.mp4", sourceFrames: f.frames, hasAudio: true, frames: f.frames)])
        draft.clips[0].grade = f.grade
        try draft.validate()
        draft.split(at: 10)
        XCTAssertEqual(draft.clips.last?.grade, f.grade)
        draft.extractAudio(0)
        XCTAssertNil(draft.audio?.first?.clip.grade)
        try draft.validate()
        draft.clips[0].grade?.ev = 31
        XCTAssertThrowsError(try draft.validate())
    }

    private func check(_ image: CGImage, _ f: Fixture) throws {
        // Compare decoded RGB just as ffmpeg does, without a second display conversion.
        let ctx = try XCTUnwrap(CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
            space: image.colorSpace ?? GradeRenderer.space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        for (y, expected) in [(3, f.inside), (7, f.outside)] {
            let patch = try XCTUnwrap(image.cropping(to: CGRect(x: image.width/2, y: image.height*y/10, width: 6, height: 6)))
            ctx.draw(patch, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            let p = try XCTUnwrap(ctx.data).assumingMemoryBound(to: UInt8.self)
            for c in 0...2 { XCTAssertEqual(Int(p[c]), expected[c], accuracy: f.tolerance, "channel \(c), y=\(y)") }
        }
    }

    func testPreviewAndExport() async throws {
        let f = try fixture()
        let store = DraftStore(root: URL.temporaryDirectory.appending(path: UUID().uuidString))
        try store.prepare()
        defer { try? FileManager.default.removeItem(at: store.root) }
        let source = store.media.appending(path: "grade.mp4")
        let writer = try AVAssetWriter(outputURL: source, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 360, AVVideoHeightKey: 640])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: 360, kCVPixelBufferHeightKey as String: 640])
        writer.add(input)
        XCTAssertTrue(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        var pixel: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, try XCTUnwrap(adaptor.pixelBufferPool), &pixel)
        let buffer = try XCTUnwrap(pixel)
        CVPixelBufferLockBaseAddress(buffer, [])
        let ptr = try XCTUnwrap(CVPixelBufferGetBaseAddress(buffer)).assumingMemoryBound(to: UInt32.self)
        let rgb = UInt32(0xff000000 + f.input[0] * 65536 + f.input[1] * 256 + f.input[2])
        ptr.update(repeating: rgb, count: CVPixelBufferGetBytesPerRow(buffer) * 640 / 4)
        CVPixelBufferUnlockBaseAddress(buffer, [])
        for frame in 0..<f.frames {
            while !input.isReadyForMoreMediaData && writer.status == .writing { try await Task.sleep(for: .milliseconds(5)) }
            XCTAssertTrue(adaptor.append(buffer, withPresentationTime: .frame(frame)))
        }
        input.markAsFinished()
        await writer.finishWriting()
        var draft = Timeline(clips: [Clip(file: source.lastPathComponent, sourceFrames: f.frames, hasAudio: false, frames: f.frames)])
        draft.clips[0].grade = f.grade
        try store.save(draft)
        XCTAssertEqual(try store.read(), draft)
        let project = try await ProjectFile.prepare(draft, media: store.media)
        defer { project.discard() }
        let restored = try await ProjectFile.read(project.url, into: store.media)
        XCTAssertEqual(restored.clips[0].grade, f.grade)
        let movie = try await Movie.build(restored, media: store.media)
        let preview = AVAssetImageGenerator(asset: movie.composition)
        preview.videoComposition = movie.preview().videoComposition
        let raw = try await movie.sources[0].image(offset: 0)
        let sample = try await GradeSample.make(raw, clip: restored.clips[0], grade: f.grade, vertical: true)
        try check(sample.image, f)
        try check(try await preview.image(at: .frame(10)).image, f)
        let file = store.root.appending(path: "graded.mp4")
        try await movie.export(to: file)
        let exported = AVURLAsset(url: file)
        let duration = try await exported.load(.duration)
        XCTAssertEqual(duration, .frame(f.frames))
        try check(try await AVAssetImageGenerator(asset: exported).image(at: .frame(10)).image, f)
        let evidence = XCTAttachment(contentsOfFile: file)
        evidence.lifetime = .keepAlways
        add(evidence)
    }
}
