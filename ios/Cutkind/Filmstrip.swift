// SPDX-License-Identifier: GPL-3.0-or-later
import AVFoundation
import SwiftUI
import UIKit

// On iPad the context menu can take the touch before the parent drag starts.
// Read the initial position without competing with the menu or the scrub.
private struct PictureTouch: UIGestureRecognizerRepresentable {
    let seek: (CGFloat) -> Void

    final class Observer: UIGestureRecognizer {
        var onTouch: ((CGPoint) -> Void)?

        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
            if let touch = touches.first {
                onTouch?(touch.location(in: nil))
            }
            state = .failed
        }
    }

    func makeUIGestureRecognizer(context: Context) -> Observer {
        let observer = Observer()
        updateUIGestureRecognizer(observer, context: context)
        return observer
    }

    func updateUIGestureRecognizer(_ observer: Observer, context: Context) {
        let converter = context.converter
        observer.onTouch = { point in seek(converter.convert(globalPoint: point, to: .local).x) }
    }
}

struct Filmstrip: View {
    @ObservedObject var editor: Editor

    @State private var editingAudio: AudioItem?
    @State private var lane = 0
    private enum DragMode {
        case idle, scrub
        case pending(Clip)
        case volume(Clip, Int, CGPoint)
    }
    @GestureState private var drag = DragMode.idle
    private let videoHeight: CGFloat = 58
    private let audioHeight: CGFloat = 44
    private let rowSpacing: CGFloat = 6
    private let rulerHeight: CGFloat = 27

    var body: some View {
        let draft = editor.draft
        let lanes = Array(Set((draft.audio ?? []).map(\.lane))).sorted()
        let active = lanes.contains(lane) ? lane : lanes.first
        let height = rulerHeight + videoHeight + rowSpacing + audioHeight + 6
            + (active == nil ? 0 : audioHeight + rowSpacing)
        HStack(alignment: .top, spacing: 8) {
            VStack(spacing: rowSpacing) {
                trackLabel("Video", icon: "video.fill", color: Ink.rose, height: videoHeight)
                trackLabel("Audio", icon: "waveform", color: Ink.mint, height: audioHeight)
                if let active {
                    if lanes.count > 1 {
                        Menu {
                            ForEach(lanes, id: \.self) { id in
                                Button("Audio \(id + 1)") { lane = id }
                            }
                        } label: { trackLabel("A\(active + 1)", icon: "chevron.up.chevron.down", color: Ink.mint, height: audioHeight) }
                    } else {
                        trackLabel("A\(active + 1)", icon: "speaker.wave.2", color: Ink.mint, height: audioHeight)
                    }
                }
            }
            .padding(.top, rulerHeight)
            .accessibilityHidden(lanes.count < 2)

            GeometryReader { geometry in
                let width = geometry.size.width
                let scale = width / CGFloat(max(1, draft.duration))
                let x = CGFloat(editor.frame) * scale
                ZStack(alignment: .topLeading) {
                    ruler(draft).frame(height: rulerHeight).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: rowSpacing) {
                        videoRow(draft, scale: scale)
                            .gesture(PictureTouch { x in
                                guard scale > 0 else { return }
                                let frame = Int((x / scale).rounded())
                                if frame != editor.frame { editor.seek(frame) }
                            })
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel("Video timeline")
                            .accessibilityValue(Timeline.timecode(editor.frame))
                            .accessibilityAdjustableAction(adjust)
                        AudioRow(editor: editor, width: width, scale: scale)
                            .frame(height: audioHeight)
                            .overlay(alignment: .leading) {
                                HStack(spacing: 0) {
                                    ForEach(Array(draft.clips.enumerated()), id: \.element.id) { i, clip in
                                        volumeLine(clip).frame(width: CGFloat(draft.pictureFrames(i)) * scale)
                                    }
                                }.allowsHitTesting(false)
                            }
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel("Audio timeline")
                            .accessibilityValue([Timeline.timecode(editor.frame), editor.selected?.audioStatus,
                                                 editor.selected?.volumeLabel]
                                .compactMap { $0 }.joined(separator: ", "))
                            .accessibilityAdjustableAction(adjust)
                        if let active {
                            extracted(draft, lane: active, scale: scale)
                                .frame(width: width, height: audioHeight, alignment: .leading)
                        }
                    }
                    .padding(.top, rulerHeight)
                    Capsule().fill(.white).allowsHitTesting(false).frame(width: 3, height: height - 21)
                        .shadow(color: .black.opacity(0.7), radius: 2).offset(x: x - 1.5, y: 21)
                    RoundedRectangle(cornerRadius: 2).fill(.white).allowsHitTesting(false).frame(width: 11, height: 7)
                        .offset(x: x - 5.5, y: 18)
                    if case let .volume(_, level, point) = drag {
                        Text("\(level)%").font(.caption.bold().monospacedDigit())
                            .padding(.horizontal, 8).padding(.vertical, 4).background(Ink.canvas, in: Capsule())
                            .position(x: min(width - 30, max(30, point.x)), y: point.y - 56)
                            .allowsHitTesting(false)
                    }
                }
                .frame(width: width, height: height, alignment: .topLeading)
                .contentShape(Rectangle())
                .simultaneousGesture(timelineDrag(draft, lane: active, scale: scale))
            }
        }
        .frame(height: height).padding(.leading, 10).padding(.trailing, 16)
        .sheet(item: $editingAudio) { item in
            AudioPanel(clip: item.clip, limit: editor.draft.audioLimit(item), detached: true) { sound, join in
                editor.edit { $0.setAudio(item, sound: sound == ClipSound() ? nil : sound, join: join) }
            }
        }
    }

    private func lineY(_ volume: Int) -> CGFloat {
        audioHeight - 5 - (audioHeight - 25) * CGFloat(volume) / CGFloat(ClipSound.maxVolume)
    }

    private func volumeLine(_ clip: Clip) -> some View {
        let level: Int
        if case let .volume(target, value, _) = drag, target.id == clip.id {
            level = value
        } else {
            level = clip.sound?.volume ?? 100
        }
        return Capsule().fill(.white).frame(height: 2)
            .shadow(color: Ink.canvas, radius: 1).padding(.horizontal, 3)
            .offset(y: lineY(level) - audioHeight / 2)
            .opacity(clip.hasAudio ? 1 : 0).allowsHitTesting(false)
    }

    private func hitVolume(_ point: CGPoint, draft: Timeline, lane: Int?, scale: CGFloat) -> Clip? {
        let frame = Int(point.x / scale)
        let y = point.y - rulerHeight - videoHeight - rowSpacing
        let clip: Clip
        let localY: CGFloat
        if (0..<audioHeight).contains(y), frame < draft.start(draft.clips.count) {
            clip = draft.clips[draft.index(at: frame)]
            localY = y
        } else if let lane, let item = draft.audio?.filter({
            $0.lane == lane && $0.start <= frame && frame < $0.end
        }).max(by: { $0.start < $1.start }) {
            clip = item.clip
            localY = y - audioHeight - rowSpacing
        } else { return nil }
        guard clip.hasAudio, (0..<audioHeight).contains(localY),
              abs(localY - lineY(clip.sound?.volume ?? 100)) <= 14 else { return nil }
        return clip
    }

    private func timelineDrag(_ draft: Timeline, lane: Int?, scale: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .updating($drag) { value, state, _ in
                guard scale > 0 else { return }
                if case .idle = state {
                    state = hitVolume(value.startLocation, draft: draft, lane: lane, scale: scale)
                        .map(DragMode.pending) ?? .scrub
                }
                let dx = abs(value.translation.width), dy = value.translation.height
                switch state {
                case .pending(let clip), .volume(let clip, _, _):
                    if case .pending = state {
                        guard max(dx, abs(dy)) >= 5 else { return }
                        guard abs(dy) > dx else { state = .scrub; return }
                    }
                    let level = (clip.sound ?? ClipSound()).draggedVolume(dy: dy)
                    state = .volume(clip, level, value.startLocation)
                default: break
                }
            }
            .onChanged { value in
                guard scale > 0 else { return }
                switch drag {
                case .idle:
                    // Seek on touch-down so the long-press menu uses the frame under the finger.
                    guard hitVolume(value.startLocation, draft: draft, lane: lane, scale: scale) == nil else { return }
                case .scrub: break
                default: return
                }
                editor.seek(Int((value.location.x / scale).rounded()))
            }
            .onEnded { value in
                guard scale > 0 else { return }
                if case let .volume(clip, level, _) = drag {
                    editor.edit { $0.setVolume(level, for: clip.id) }
                } else {
                    editor.seek(Int((value.location.x / scale).rounded()))
                }
            }
    }

    private func extracted(_ draft: Timeline, lane: Int, scale: CGFloat) -> some View {
        let items = (draft.audio ?? []).filter { $0.lane == lane }.sorted { $0.start < $1.start }
        return ZStack(alignment: .leading) {
            Color.clear
            ForEach(items) { item in
                let w = CGFloat(item.clip.frames) * scale
                RoundedRectangle(cornerRadius: 7).fill(item.clip.muted ? Ink.soft.opacity(0.25) : Ink.mint.opacity(0.28))
                    .overlay {
                        if w > 26 {
                            Label(item.clip.muted ? "Muted" : "Extracted audio",
                                  systemImage: item.clip.muted ? "speaker.slash" : "waveform")
                                .font(.caption2).lineLimit(1).foregroundStyle(Ink.mint).padding(.horizontal, 6)
                                .offset(y: -11)
                        }
                    }
                    .frame(width: max(1, w - 2), height: audioHeight)
                    .overlay { volumeLine(item.clip) }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Extracted audio volume")
                    .accessibilityValue(item.clip.volumeLabel ?? "")
                    .accessibilityAdjustableAction { direction in
                        let level = (item.clip.sound?.volume ?? 100) + (direction == .increment ? 1 : -1)
                        editor.edit { $0.setVolume(level, for: item.id) }
                    }
                    .contentShape(Rectangle())
                    .contextMenu {
                        if draft.canSplitAudio(item, at: editor.frame) {
                            Button("Split track here", systemImage: "scissors") {
                                editor.edit { $0.splitAudio(item, at: editor.frame) }
                            }
                        }
                        let target = draft.audioLimit(item) >= 2 ? item : draft.audioNeighbor(item, before: false)
                        if let target, draft.audioLimit(target) >= 2 {
                            TransitionMenu(join: target.clip.incoming, picture: false,
                                           next: target.id != item.id, limit: draft.audioLimit(target)) { join in
                                editor.edit { $0.setAudio(target, sound: target.clip.sound, join: join) }
                            }
                        }
                        Button("Edit audio", systemImage: "slider.horizontal.3") { editingAudio = item }
                        Button(item.clip.muted ? "Unmute" : "Mute",
                               systemImage: item.clip.muted ? "speaker.wave.2" : "speaker.slash") {
                            editor.edit { next in
                                if let i = next.audio?.firstIndex(of: item) { next.audio?[i].clip.muted.toggle() }
                            }
                        }
                        Button("Delete audio clip", systemImage: "trash", role: .destructive) {
                            editor.edit { $0.removeAudio(item) }
                        }
                    }
                    .offset(x: CGFloat(item.start) * scale)
            }
        }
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
            let scale = size.width / CGFloat(max(1, draft.duration))
            for marker in draft.markers ?? [] {
                context.fill(Path(CGRect(x: CGFloat(marker) * scale, y: 13, width: 2, height: 9)), with: .color(.yellow))
            }
            for title in draft.titles ?? [] {
                context.fill(Path(CGRect(x: CGFloat(title.cue.start) * scale, y: 22,
                    width: CGFloat(title.cue.frames) * scale, height: 2)), with: .color(Ink.lilac))
            }
            for layer in draft.adjustments ?? [] {
                context.fill(Path(CGRect(x: CGFloat(layer.start) * scale, y: 25,
                    width: CGFloat(layer.end - layer.start) * scale, height: 2)), with: .color(Ink.mint))
            }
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
                    .contentShape(Rectangle())
                    .contextMenu {
                        ClipActions(editor: editor, index: i, picture: true) { lane = $0 }
                    }
            }
        }
    }
}

private struct ClipActions: View {
    @ObservedObject var editor: Editor
    let index: Int
    let picture: Bool
    var reveal: (Int) -> Void = { _ in }

    var body: some View {
        let draft = editor.draft
        if draft.clips.indices.contains(index) {
            let clip = draft.clips[index]
            if editor.index == index && editor.canSplit {
                Button("Split track here", systemImage: "scissors") {
                    editor.edit { $0.split(at: editor.frame) }
                }
            }
            if draft.canExtract(index) {
                Button("Extract audio to audio track", systemImage: "waveform") {
                    editor.edit { next in
                        next.extractAudio(index)
                        if let lane = next.audio?.last?.lane { reveal(lane) }
                    }
                }
            }
            let target = draft.joinLimit(index, picture: picture) >= 2 ? index : index + 1
            let limit = draft.joinLimit(target, picture: picture)
            if limit >= 2 {
                TransitionMenu(join: draft.clips[target].incoming, picture: picture,
                               next: target != index, limit: limit) { join in
                    var next = draft
                    next.clips[target].incoming = join
                    editor.edit(at: next.start(target) + (join?.frames ?? 0) / 2) { $0 = next }
                }
            }
            if !picture && clip.hasAudio {
                Button(clip.muted ? "Unmute" : "Mute", systemImage: clip.muted ? "speaker.wave.2" : "speaker.slash") {
                    editor.edit { $0.clips[index].muted.toggle() }
                }
            }
            if picture && (draft.clips.count > 1 || draft.audio == nil) {
                Button("Delete clip", systemImage: "trash", role: .destructive) {
                    editor.edit(at: draft.start(index)) { $0.remove(index) }
                }
            }
        }
    }
}

private struct TransitionMenu: View {
    let join: AudioJoin?
    let picture: Bool
    let next: Bool
    let limit: Int
    let apply: (AudioJoin?) -> Void

    var body: some View {
        Menu {
            ForEach(AudioJoin.Style.allCases.filter { $0.isPicture == picture }, id: \.self) { style in
                Button(style.title) { apply(AudioJoin(style: style, frames: join?.frames ?? min(15, limit))) }
            }
            if join != nil { Button("Remove transition", systemImage: "xmark") { apply(nil) } }
        } label: {
            Label(join != nil ? "Change transition" : next ? "Transition to next clip" : "Add transition",
                  systemImage: "rectangle.on.rectangle")
        }
    }
}

private extension Clip {
    var volumeLabel: String? { hasAudio ? "\(sound?.volume ?? 100)% volume" : nil }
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

        let audio: [AudioItem]?

        init(width: CGFloat, clips: [Clip], audio: [AudioItem]?) {
            self.audio = audio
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
        let request = Request(width: width, clips: draft.clips, audio: draft.audio)
        HStack(spacing: 0) {
            ForEach(Array(draft.clips.enumerated()), id: \.element.id) { i, clip in
                let w = CGFloat(draft.pictureFrames(i)) * scale
                let hasDetachedSound = draft.audio?.contains {
                    $0.start < draft.start(i + 1) && $0.end > draft.start(i) && !$0.clip.muted
                } == true
                let status = hasDetachedSound ? nil : clip.audioStatus
                let color = status == nil ? Ink.mint : Ink.soft
                RoundedRectangle(cornerRadius: 7).fill(color.opacity(0.13))
                    .overlay {
                        if i == selected {
                            RoundedRectangle(cornerRadius: 7).strokeBorder(color, lineWidth: 1.5)
                        }
                        if let status {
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
                    .contentShape(Rectangle())
                    .contextMenu {
                        if clip.hasAudio { ClipActions(editor: editor, index: i, picture: false) }
                    }
            }
        }
        .frame(width: width, alignment: .leading)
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
                }.allowsHitTesting(false)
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
        .task(id: samples) {
            let asset = AVURLAsset(url: url)
            let generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 240, height: 240)
            generator.requestedTimeToleranceBefore = .frame(1)
            generator.requestedTimeToleranceAfter = .frame(1)
            var frames: [UIImage] = []
            for sample in samples {
                guard !Task.isCancelled else { return }
                if let frame = try? await generator.image(at: .frame(sample)) {
                    frames.append(UIImage(cgImage: frame.image))
                }
            }
            if !Task.isCancelled { images = frames }
        }
    }

    private var samples: [Int] {
        (0..<count).map { clip.sourceFrame(at: length * (2 * $0 + 1) / (2 * count)) }
    }
}
