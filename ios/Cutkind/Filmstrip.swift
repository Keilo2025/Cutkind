// SPDX-License-Identifier: GPL-3.0-or-later
import AVFoundation
import SwiftUI

struct Filmstrip: View {
    @ObservedObject var editor: Editor

    private let videoHeight: CGFloat = 58
    private let audioHeight: CGFloat = 44
    private let rowSpacing: CGFloat = 6
    private let rulerHeight: CGFloat = 27

    var body: some View {
        let draft = editor.draft
        let height = rulerHeight + videoHeight + rowSpacing + audioHeight + 6
        HStack(alignment: .top, spacing: 8) {
            VStack(spacing: rowSpacing) {
                trackLabel("Video", icon: "video.fill", color: Ink.rose, height: videoHeight)
                trackLabel("Audio", icon: "waveform", color: Ink.mint, height: audioHeight)
            }
            .padding(.top, rulerHeight)
            .accessibilityHidden(true)

            GeometryReader { geometry in
                let width = geometry.size.width
                let scale = width / CGFloat(max(1, draft.duration))
                let x = CGFloat(editor.frame) * scale
                ZStack(alignment: .topLeading) {
                    ruler(draft).frame(height: rulerHeight).accessibilityHidden(true)
                    VStack(spacing: rowSpacing) {
                        videoRow(draft, scale: scale)
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel("Video timeline")
                            .accessibilityValue(Timeline.timecode(editor.frame))
                            .accessibilityAdjustableAction(adjust)
                        AudioRow(editor: editor, width: width, scale: scale)
                            .frame(height: audioHeight)
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel("Audio timeline")
                            .accessibilityValue([Timeline.timecode(editor.frame), editor.selected?.audioStatus]
                                .compactMap { $0 }.joined(separator: ", "))
                            .accessibilityAdjustableAction(adjust)
                    }
                    .padding(.top, rulerHeight)
                    Capsule().fill(.white).frame(width: 3, height: height - 21)
                        .shadow(color: .black.opacity(0.7), radius: 2).offset(x: x - 1.5, y: 21)
                    RoundedRectangle(cornerRadius: 2).fill(.white).frame(width: 11, height: 7)
                        .offset(x: x - 5.5, y: 18)
                }
                .frame(width: width, height: height, alignment: .topLeading)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged {
                    guard scale > 0 else { return }
                    editor.seek(Int(($0.location.x / scale).rounded()))
                })
            }
        }
        .frame(height: height).padding(.leading, 10).padding(.trailing, 16)
    }

    private func adjust(_ direction: AccessibilityAdjustmentDirection) {
        editor.seek(editor.frame + (direction == .increment ? 1 : -1))
    }

    private func trackLabel(_ title: String, icon: String, color: Color, height: CGFloat) -> some View {
        VStack(spacing: 3) {
            Image(systemName: icon).font(.subheadline)
            Text(title).font(.caption2.weight(.medium)).lineLimit(1).minimumScaleFactor(0.75)
        }
        .foregroundStyle(color).frame(width: 40, height: height)
    }

    private func ruler(_ draft: Timeline) -> some View {
        Canvas { context, size in
            for tick in 0...24 {
                let at = size.width * CGFloat(tick) / 24
                let major = tick.isMultiple(of: 6)
                let mark = CGRect(x: at, y: major ? 14 : 18, width: 1, height: major ? 7 : 3)
                context.fill(Path(mark), with: .color(Ink.soft.opacity(0.55)))
                if major {
                    let seconds = Double(draft.duration) * Double(tick) / 24 / Double(Timeline.fps)
                    let label = seconds < 60 ? String(format: "%.1fs", seconds) :
                        String(format: "%d:%02d", Int(seconds) / 60, Int(seconds) % 60)
                    context.draw(Text(label).font(.caption2.monospacedDigit()).foregroundStyle(Ink.soft),
                                 at: CGPoint(x: at, y: 6),
                                 anchor: tick == 0 ? .leading : tick == 24 ? .trailing : .center)
                }
            }
        }
    }

    private func videoRow(_ draft: Timeline, scale: CGFloat) -> some View {
        let selected = editor.index
        return HStack(spacing: 0) {
            ForEach(Array(draft.clips.enumerated()), id: \.element.id) { i, clip in
                let length = draft.pictureFrames(i)
                let w = CGFloat(length) * scale
                Thumbnails(clip: clip, length: length, url: editor.store.media.appending(path: clip.file),
                           count: min(12, max(1, Int(ceil(w / 45)))))
                    .frame(width: max(0, w-2), height: videoHeight).clipped()
                    .clipShape(RoundedRectangle(cornerRadius: 7))
                    .overlay {
                        if i == selected {
                            RoundedRectangle(cornerRadius: 7).strokeBorder(Ink.rose, lineWidth: 2.5)
                        }
                    }
                    .overlay(alignment: .bottomLeading) {
                        if w > 34 && (clip.muted || clip.sound != nil || clip.incoming != nil) {
                            Image(systemName: clip.muted ? "speaker.slash.fill" : "waveform").font(.caption)
                                .padding(4).background(.black.opacity(0.65), in: Circle()).padding(5)
                        }
                    }
                    .frame(width: w)
            }
        }
    }
}

private extension Clip {
    var audioStatus: String? {
        if !hasAudio { return "No audio" }
        if muted { return "Muted" }
        if sound?.volume == 0 { return "0% volume" }
        return nil
    }
}

private struct AudioRow: View {
    @ObservedObject var editor: Editor
    let width: CGFloat
    let scale: CGFloat
    @State private var levels: [Float]?
    @State private var failed = false

    // Reframing the picture or moving the playhead leaves the mix unchanged.
    private struct Request: Equatable {
        let columns: Int
        let clips: [Clip]

        init(width: CGFloat, clips: [Clip]) {
            columns = max(1, Int(width / 2.5))
            self.clips = clips.map { clip in
                var audio = clip
                audio.fill = false
                audio.framing = nil
                return audio
            }
        }
    }

    var body: some View {
        let draft = editor.draft
        let selected = editor.index
        let request = Request(width: width, clips: draft.clips)
        HStack(spacing: 0) {
            ForEach(Array(draft.clips.enumerated()), id: \.element.id) { i, clip in
                let w = CGFloat(draft.pictureFrames(i)) * scale
                let color = clip.audioStatus == nil ? Ink.mint : Ink.soft
                RoundedRectangle(cornerRadius: 7).fill(color.opacity(0.13))
                    .overlay {
                        if i == selected {
                            RoundedRectangle(cornerRadius: 7).strokeBorder(color, lineWidth: 1.5)
                        }
                        if let status = clip.audioStatus {
                            if w > 85 {
                                Label(status, systemImage: "speaker.slash")
                            } else if w > 24 {
                                Image(systemName: "speaker.slash")
                            }
                        } else if failed {
                            if w > 124 { Text("Waveform unavailable") }
                            else if w > 24 { Image(systemName: "exclamationmark.triangle") }
                        } else if levels == nil && w > 32 {
                            ProgressView().controlSize(.small).tint(Ink.mint)
                        }
                    }
                    .frame(width: max(0, w - 2)).frame(width: w)
            }
        }
        .font(.caption2.weight(.medium)).lineLimit(1).foregroundStyle(Ink.soft)
        .overlay {
            if let levels, !levels.isEmpty {
                Canvas { context, size in
                    let step = size.width / CGFloat(levels.count)
                    var path = Path()
                    for (i, value) in levels.enumerated() where value > 0 {
                        let amplitude = min(1, sqrt(CGFloat(value) * 2.5))
                        let height = max(1, (size.height - 10) * amplitude)
                        let x = (CGFloat(i) + 0.5) * step
                        path.move(to: CGPoint(x: x, y: (size.height - height) / 2))
                        path.addLine(to: CGPoint(x: x, y: (size.height + height) / 2))
                    }
                    context.stroke(path, with: .color(Ink.mint),
                                   style: StrokeStyle(lineWidth: step * 0.64, lineCap: .round))
                }
            }
        }
        .task(id: request, priority: .utility) {
            levels = nil
            failed = false
            do {
                let values = try await editor.waveform(columns: request.columns) { partial in
                    if !Task.isCancelled { levels = partial }
                }
                if !Task.isCancelled { levels = values }
            } catch {
                if !Task.isCancelled { levels = nil; failed = true }
            }
        }
    }
}

private struct Thumbnails: View {
    let clip: Clip
    let length: Int
    let url: URL
    let count: Int
    @State private var images: [UIImage] = []
    var body: some View {
        GeometryReader { geometry in
            HStack(spacing: 0) {
                ForEach(0..<count, id: \.self) { i in
                    Group {
                        if images.indices.contains(i) {
                            Image(uiImage: images[i]).resizable().scaledToFill()
                        } else { Ink.lilac.opacity(0.25) }
                    }
                    .frame(width: geometry.size.width / CGFloat(count), height: geometry.size.height).clipped()
                }
            }
        }
        .task(id: [clip.first, length, count]) {
            let asset = AVURLAsset(url: url)
            let generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 240, height: 240)
            generator.requestedTimeToleranceBefore = .frame(1)
            generator.requestedTimeToleranceAfter = .frame(1)
            var frames: [UIImage] = []
            for i in 0..<count {
                let sample = clip.first + length * (2*i + 1) / (2*count)
                guard !Task.isCancelled else { return }
                if let frame = try? await generator.image(at: .frame(sample)) {
                    frames.append(UIImage(cgImage: frame.image))
                }
            }
            if !Task.isCancelled { images = frames }
        }
    }
}
