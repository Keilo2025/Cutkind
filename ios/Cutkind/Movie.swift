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
        let clip: Clip
        let displaySize: CGSize

        func image(offset: Int) async throws -> CGImage {
            let generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 1920, height: 1920)
            generator.requestedTimeToleranceBefore = .zero
            generator.requestedTimeToleranceAfter = .zero
            return try await generator.image(at: start + .frame(clip.sourceFrame(at: min(clip.frames - 1, max(0, offset))))).image
        }
    }

    let composition: AVComposition
    let picture: AVVideoComposition
    let audioMix: AVAudioMix?
    let sources: [Source]
    let retimedDuration: CMTime?
    private let retimedAudio: [UUID: RetimedAudio]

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

    static func build(_ draft: Timeline, media: URL, reusing previous: Movie? = nil) async throws -> Movie {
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
        var retimedAudio: [UUID: RetimedAudio] = [:]
        let duration = draft.duration
        let captions = draft.captions.flatMap { $0.visible && !$0.cues.isEmpty ? $0 : nil }
        let templates = Templates(titles: draft.titles ?? [], layers: draft.adjustments ?? [], graphics: draft.graphics ?? [])
        let custom = draft.graphics != nil || captions != nil || draft.clips.contains { $0.grade != nil || $0.incoming?.style.isPicture == true }
            || draft.titles != nil || draft.adjustments != nil || duration > draft.start(draft.clips.count)
        func insertSound(_ clip: Clip, asset: AVURLAsset, range: CMTimeRange,
                         cursor: CMTime, outgoing: AudioJoin?) async throws {
            guard !clip.muted, clip.hasAudio else { return }
            guard let sound = try await asset.loadTracks(withMediaType: .audio).first else {
                throw EditError("The source audio is missing.")
            }
            let available = try await sound.load(.timeRange)
            let spans = try clip.mappings(in: range, cursor: cursor, output: 0..<clip.frames)
            let audible = spans.compactMap { $0.frozen ? nil : $0.intersectingSource(available) }
            guard clip.ramp != nil, !audible.isEmpty else {
                try soundtrack.insert(sound, spans: audible, clip: clip, outgoing: outgoing, cursor: cursor)
                return
            }
            let pcm: RetimedAudio
            if let cached = previous?.retimedAudio[clip.id], cached.matches(source: asset.url, clip: clip) {
                pcm = cached
            } else {
                pcm = RetimedAudio(source: asset.url, clip: clip)
                try pcm.render(asset: asset, track: sound, spans: audible, cursor: cursor)
            }
            retimedAudio[clip.id] = pcm
            let mapped = audible.map {
                TimingMap(source: CMTimeRange(start: $0.target.start - cursor, duration: $0.target.duration),
                          target: $0.target, frozen: false)
            }
            try await soundtrack.insert(pcm.track(), spans: mapped, clip: clip, outgoing: outgoing, cursor: cursor)
        }
        for (index, clip) in draft.clips.enumerated() {
            try Task.checkCancellation()
            let url = media.appending(path: clip.file)
            let asset = assets[clip.file] ?? AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
            assets[clip.file] = asset
            guard let source = try await asset.loadTracks(withMediaType: .video).first else {
                throw EditError("A video is missing or can’t be decoded.")
            }
            let (range, size, rotation) = try await source.load(.timeRange, .naturalSize, .preferredTransform)
            guard size.width > 0, size.height > 0 else {
                throw EditError("A clip extends beyond its source video.")
            }
            // A dip switches pictures at its midpoint, while audio spans the full overlap.
            let incoming = clip.incoming.flatMap { $0.style.isPicture ? $0 : nil }
            let outgoing = draft.outgoing(index).flatMap { $0.style.isPicture ? $0 : nil }
            let lead = (incoming?.frames ?? 0) / 2
            let tail = (outgoing?.frames ?? 0) / 2
            let picture = lead..<(draft.pictureFrames(index) + tail)
            let pictureStart = cursor + .frame(lead)
            sources.append(Source(asset: asset, start: range.start, clip: clip,
                                  displaySize: CGRect(origin: .zero, size: size).applying(rotation).size))
            for span in try clip.mappings(in: range, cursor: cursor, output: picture) {
                try Task.checkCancellation()
                try span.insert(on: video, from: source)
            }
            try await insertSound(clip, asset: asset, range: range, cursor: cursor, outgoing: draft.outgoing(index))
            let instruction = AVMutableVideoCompositionInstruction()
            instruction.timeRange = CMTimeRange(start: pictureStart, duration: .frame(picture.count))
            let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: video)
            layer.setTransform(placement(size: size, rotation: rotation, canvas: canvas, fill: clip.fill,
                                         framing: clip.framing ?? Framing()), at: pictureStart)
            instruction.layerInstructions = [layer]
            if custom {
                instructions.append(PictureInstruction(instruction, track: captions, duration: duration, templates: templates,
                                                       incoming: incoming, outgoing: outgoing, grade: clip.grade))
            } else {
                instructions.append(instruction)
            }
            cursor = cursor + .frame(draft.pictureFrames(index))
        }
        for item in (draft.audio ?? []).sorted(by: { $0.start < $1.start }) {
            try Task.checkCancellation()
            let clip = item.clip
            let asset = assets[clip.file] ?? AVURLAsset(url: media.appending(path: clip.file),
                options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
            assets[clip.file] = asset
            guard let source = try await asset.loadTracks(withMediaType: .video).first else {
                throw EditError("The source for an extracted audio clip is missing.")
            }
            let range = try await source.load(.timeRange)
            try await insertSound(clip, asset: asset, range: range, cursor: .frame(item.start),
                                  outgoing: draft.audioNeighbor(item, before: false)?.clip.incoming)
        }
        if cursor < .frame(duration) {
            let blank = AVMutableVideoCompositionInstruction()
            blank.timeRange = CMTimeRange(start: cursor, end: .frame(duration))
            video.insertEmptyTimeRange(blank.timeRange)
            instructions.append(PictureInstruction(blank, track: captions, duration: duration, templates: templates))
        }
        let picture = AVMutableVideoComposition()
        picture.renderSize = canvas
        picture.frameDuration = .frame(1)
        if instructions.first is PictureInstruction {
            picture.customVideoCompositorClass = PictureCompositor.self
        }
        picture.instructions = instructions
        let retimed = draft.allClips.contains { $0.ramp != nil }
        return Movie(composition: composition, picture: picture, audioMix: try soundtrack.mix(draft), sources: sources,
                     retimedDuration: retimed ? .frame(duration) : nil, retimedAudio: retimedAudio)
    }

    func preview() -> AVPlayerItem {
        let item = AVPlayerItem(asset: composition)
        item.audioMix = audioMix
        #if targetEnvironment(simulator)
        let live = picture.mutableCopy() as! AVMutableVideoComposition
        live.customVideoCompositorClass = PictureCompositor.self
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
        if let retimedDuration {
            session.timeRange = CMTimeRange(start: .zero, duration: retimedDuration)
        }
        session.shouldOptimizeForNetworkUse = true
        try await session.export(to: file, as: .mp4)
    }
}

import CoreImage

private final class PictureInstruction: NSObject, AVVideoCompositionInstructionProtocol {
    let renderer: GradeRenderer?
    let video: AVVideoCompositionInstruction
    let track: CaptionTrack?
    let templates: Templates
    let incoming: AudioJoin?
    let outgoing: AudioJoin?
    let duration: Int
    var timeRange: CMTimeRange { video.timeRange }
    var enablePostProcessing: Bool { false }
    var containsTweening: Bool { true }
    var requiredSourceTrackIDs: [NSValue]? { video.layerInstructions.map { NSNumber(value: $0.trackID) } }
    var passthroughTrackID: CMPersistentTrackID { kCMPersistentTrackID_Invalid }

    init(_ video: AVVideoCompositionInstruction, track: CaptionTrack?, duration: Int, templates: Templates,
         incoming: AudioJoin? = nil, outgoing: AudioJoin? = nil, grade: Grade? = nil) {
        renderer = grade.map(GradeRenderer.init)
        self.incoming = incoming
        self.outgoing = outgoing
        self.video = video
        self.track = track
        self.templates = templates
        self.duration = duration
    }
}

// One compositor for caption preview and export. Also used for plain simulator
// preview where the default live compositor can fail with -19230.
private final class PictureCompositor: NSObject, AVVideoCompositing {
    private let titleImage = TextOverlay()
    private let captionImage = TextOverlay()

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
        let edit = request.videoCompositionInstruction as? PictureInstruction
        guard let instruction = edit?.video ?? (request.videoCompositionInstruction as? AVVideoCompositionInstruction),
              let output = request.renderContext.newPixelBuffer() else {
            request.finish(with: EditError("Couldn’t render this frame."))
            return
        }
        var frame = CIImage(color: .black)
        if let layer = instruction.layerInstructions.first {
            guard layer.getTransformRamp(for: request.compositionTime, start: &transform, end: nil, timeRange: nil),
                  let source = request.sourceFrame(byTrackID: layer.trackID) else {
                request.finish(with: EditError("Couldn’t read this frame."))
                return
            }
            let image = edit?.renderer == nil ? CIImage(cvPixelBuffer: source) : GradeRenderer.source(source)
            func flip(_ h: CGFloat) -> CGAffineTransform {
                CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: h)
            }
            let mapping = flip(image.extent.height).concatenating(transform)
                .concatenating(flip(request.renderContext.size.height))
            frame = image.transformed(by: mapping).composited(over: frame)
        }
        if let edit {
            if let renderer = edit.renderer {
                do { frame = try renderer.apply(frame, size: request.renderContext.size) }
                catch { request.finish(with: error); return }
            }
            func dip(_ join: AudioJoin, from start: CMTime) {
                let offset = (request.compositionTime - start).convertScale(30, method: .roundHalfAwayFromZero).value
                guard offset >= 0, offset < join.frames else { return }
                let t = CGFloat(offset) / CGFloat(join.frames - 1)
                let channel: CGFloat = join.style == .white ? 1 : 0
                let color = CIColor(red: channel, green: channel, blue: channel, alpha: 1 - abs(2 * t - 1))
                frame = CIImage(color: color).composited(over: frame)
            }
            if let join = edit.incoming { dip(join, from: edit.timeRange.start - .frame(join.frames / 2)) }
            if let join = edit.outgoing { dip(join, from: edit.timeRange.end - .frame(join.frames / 2)) }
            let n = Int(request.compositionTime.convertScale(30, method: .roundHalfAwayFromZero).value)
            for layer in edit.templates.layers where layer.start <= n && n < layer.end {
                frame = layer.apply(to: frame)
            }
            if let title = edit.templates.title(at: n),
               let text = titleImage.draw(track: CaptionTrack(format: title.format), cue: title.cue,
                                          size: request.renderContext.size) {
                frame = text.composited(over: frame)
            }
            if let graphic = edit.templates.graphics.graphic(at: n),
               let image = graphic.render(n - graphic.start, canvas: request.renderContext.size).cgImage {
                frame = CIImage(cgImage: image).composited(over: frame)
            }
            if let track = edit.track, let cue = track.cue(at: n),
               let text = captionImage.draw(track: track, cue: cue, size: request.renderContext.size,
                                            alpha: track.alpha(for: cue, at: n, duration: edit.duration)) {
                frame = text.composited(over: frame)
            }
        }
        if edit?.renderer != nil {
            GradeRenderer.context.render(frame, to: output, bounds: CGRect(origin: .zero, size: request.renderContext.size),
                                         colorSpace: GradeRenderer.space)
        } else {
            let destination = edit?.templates.layers.isEmpty == false ? GradeRenderer.context : context
            destination.render(frame, to: output)
        }
        request.finish(withComposedVideoFrame: output)
    }
}
