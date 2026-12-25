// SPDX-License-Identifier: GPL-3.0-or-later
import AVFoundation
import CoreTransferable
import UniformTypeIdentifiers

extension CMTime {
    static func frame(_ n: Int) -> CMTime {
        CMTime(value: Int64(n), timescale: CMTimeScale(Timeline.fps))
    }
}

// Photos gives us a borrowed URL that's valid only inside the importing closure.
struct PickedMovie: Transferable {
    let url: URL
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .movie) { received in
            let target = URL.temporaryDirectory.appending(path: UUID().uuidString)
                .appendingPathExtension(received.file.pathExtension)
            try FileManager.default.copyItem(at: received.file, to: target)
            return PickedMovie(url: target)
        }
    }
}

struct Movie {
    // A drag needs pixels outside the current crop. Decode one uncropped frame
    // from the same asset and source time used by the composition.
    struct Source {
        let asset: AVAsset
        let start: CMTime
        let displaySize: CGSize

        func image(offset: Int) async throws -> CGImage {
            let generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 1920, height: 1920)
            generator.requestedTimeToleranceBefore = .zero
            generator.requestedTimeToleranceAfter = .zero
            return try await generator.image(at: start + .frame(offset)).image
        }
    }

    let composition: AVComposition
    let picture: AVVideoComposition
    let audioMix: AVAudioMix?
    let sources: [Source]

    static func importClip(from url: URL, into media: URL) async throws -> Clip {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let file = UUID().uuidString + "." + url.pathExtension
        let copy = media.appending(path: file)
        try FileManager.default.copyItem(at: url, to: copy)
        do {
            let source = AVURLAsset(url: copy, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
            guard try await source.load(.isPlayable),
                  let track = try await source.loadTracks(withMediaType: .video).first else {
                throw EditError("Choose a playable video with a picture track.")
            }
            let range = try await track.load(.timeRange)
            let length = range.duration.convertScale(CMTimeScale(Timeline.fps), method: .roundTowardZero)
            guard length.isNumeric, (1...Int64(Timeline.limit)).contains(length.value) else {
                throw EditError("Choose a video between one frame and 12 hours long.")
            }
            let audio = try await source.loadTracks(withMediaType: .audio).first != nil
            return Clip(file: file, sourceFrames: Int(length.value), hasAudio: audio, frames: Int(length.value))
        } catch {
            try? FileManager.default.removeItem(at: copy)
            throw error
        }
    }

    // Use the track's display transform before scaling. Portrait phone footage often
    // stores landscape pixels and a quarter turn, sometimes with a negative origin.
    static func placement(size: CGSize, rotation: CGAffineTransform, canvas: CGSize, fill: Bool,
                          framing: Framing = Framing()) -> CGAffineTransform {
        let bounds = CGRect(origin: .zero, size: size).applying(rotation)
        let rect = framing.rect(source: bounds.size, canvas: canvas, fill: fill)
        let scale = rect.width / bounds.width
        return rotation.concatenating(CGAffineTransform(scaleX: scale, y: scale))
            .concatenating(CGAffineTransform(translationX: rect.minX - bounds.minX * scale,
                                            y: rect.minY - bounds.minY * scale))
    }

    static func build(_ draft: Timeline, media: URL) async throws -> Movie {
        try draft.validate()
        let composition = AVMutableComposition()
        guard !draft.clips.isEmpty,
              let video = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)
        else { throw EditError("Add a video to begin.") }
        let soundtrack = Soundtrack(composition)
        let canvas = draft.canvasSize
        var instructions: [AVVideoCompositionInstructionProtocol] = []
        var sources: [Source] = []
        var cursor = CMTime.zero
        var assets: [String: AVURLAsset] = [:]
        for (index, clip) in draft.clips.enumerated() {
            try Task.checkCancellation()
            let url = media.appending(path: clip.file)
            let asset = assets[clip.file] ?? AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
            assets[clip.file] = asset
            guard let source = try await asset.loadTracks(withMediaType: .video).first else {
                throw EditError("A video is missing or can’t be decoded.")
            }
            let (range, size, rotation) = try await source.load(.timeRange, .naturalSize, .preferredTransform)
            let cut = CMTimeRange(start: range.start + .frame(clip.first), duration: .frame(clip.frames))
            guard cut.end <= range.end, size.width > 0, size.height > 0 else {
                throw EditError("A clip extends beyond its source video.")
            }
            let pictureCut = CMTimeRange(start: cut.start, duration: .frame(draft.pictureFrames(index)))
            sources.append(Source(asset: asset, start: cut.start,
                                  displaySize: CGRect(origin: .zero, size: size).applying(rotation).size))
            try video.insertTimeRange(pictureCut, of: source, at: cursor)
            if !clip.muted, clip.hasAudio, let sound = try await asset.loadTracks(withMediaType: .audio).first {
                let available = try await sound.load(.timeRange)
                let overlap = CMTimeRangeGetIntersection(cut, otherRange: available)
                if overlap.duration > .zero {
                    try soundtrack.insert(sound, range: overlap, at: cursor + (overlap.start - cut.start),
                                          clip: clip, outgoing: draft.outgoing(index), cursor: cursor)
                }
            }
            let instruction = AVMutableVideoCompositionInstruction()
            instruction.timeRange = CMTimeRange(start: cursor, duration: pictureCut.duration)
            let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: video)
            layer.setTransform(placement(size: size, rotation: rotation, canvas: canvas, fill: clip.fill,
                                         framing: clip.framing ?? Framing()), at: cursor)
            instruction.layerInstructions = [layer]
            instructions.append(instruction)
            cursor = cursor + pictureCut.duration
        }
        let picture = AVMutableVideoComposition()
        picture.renderSize = canvas
        picture.frameDuration = .frame(1)
        picture.instructions = instructions
        return Movie(composition: composition, picture: picture, audioMix: soundtrack.mix, sources: sources)
    }

    func preview() -> AVPlayerItem {
        let item = AVPlayerItem(asset: composition)
        item.audioMix = audioMix
        #if targetEnvironment(simulator)
        let live = picture.mutableCopy() as! AVMutableVideoComposition
        live.customVideoCompositorClass = SimulatorPreview.self
        item.videoComposition = live
        #else
        item.videoComposition = picture
        #endif
        return item
    }

    func export(to file: URL) async throws {
        guard let session = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetHighestQuality),
              session.supportedFileTypes.contains(.mp4) else {
            throw EditError("This video can’t be exported as MP4 on this device.")
        }
        session.videoComposition = picture
        session.audioMix = audioMix
        session.shouldOptimizeForNetworkUse = true
        try await session.export(to: file, as: .mp4)
    }
}

#if targetEnvironment(simulator)
import CoreImage

// Some simulator runtimes fail live Core Animation composition with -19230.
// Read the export instructions directly, converting video coordinates to Core Image.
private final class SimulatorPreview: NSObject, AVVideoCompositing {
    private let context = CIContext(options: [.cacheIntermediates: false])
    var sourcePixelBufferAttributes: [String: any Sendable]? {
        [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
    }
    var requiredPixelBufferAttributesForRenderContext: [String: any Sendable] {
        [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
    }
    func renderContextChanged(_ newRenderContext: AVVideoCompositionRenderContext) {}
    func startRequest(_ request: AVAsynchronousVideoCompositionRequest) {
        var transform = CGAffineTransform.identity
        guard let instruction = request.videoCompositionInstruction as? AVVideoCompositionInstruction,
              let layer = instruction.layerInstructions.first,
              layer.getTransformRamp(for: request.compositionTime, start: &transform, end: nil, timeRange: nil),
              let source = request.sourceFrame(byTrackID: layer.trackID),
              let output = request.renderContext.newPixelBuffer() else {
            request.finish(with: EditError("Couldn’t render this frame."))
            return
        }
        let image = CIImage(cvPixelBuffer: source)
        func flip(_ h: CGFloat) -> CGAffineTransform {
            CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: h)
        }
        let mapping = flip(image.extent.height).concatenating(transform)
            .concatenating(flip(request.renderContext.size.height))
        let frame = image.transformed(by: mapping).composited(over: CIImage(color: .black))
        context.render(frame, to: output)
        request.finish(withComposedVideoFrame: output)
    }
}
#endif
