// SPDX-License-Identifier: GPL-3.0-or-later
import AVFoundation
import SwiftUI

struct Workspace: View {
    @ObservedObject var editor: Editor
    @Binding var photos: Bool
    @Binding var files: Bool
    @Binding var openProject: Bool
    let newEdit: () -> Void
    @State private var trimming: Clip?
    @State private var mixing: Clip?
    @State private var showMixer = false
    @State private var grading: Clip?
    @State private var editingGraphics = false
    @State private var safeMargins = false
    @State private var captioning = false
    @State private var showingHelp = false

    var body: some View {
        VStack(spacing: 0) {
            header
            if let clip = editor.selected {
                Monitor(editor: editor)
                    .overlay {
                        if safeMargins {
                            SafeGuides().aspectRatio(editor.draft.vertical ? 9.0 / 16 : 16.0 / 9, contentMode: .fit)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Video preview")
                    .accessibilityHint("Drag to reposition. Pinch to zoom. Tap to play or pause.")
                    .accessibilityValue("\(Int(((clip.framing?.zoom ?? 1) * 100).rounded()))%")
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction { editor.playPause() }
                    .contentShape(Rectangle())
                    .onTapGesture { editor.playPause() }
                    .padding(.vertical, 6)
                transport
                VStack(spacing: 6) {
                    Filmstrip(editor: editor)
                    selection(clip)
                    Divider()
                    tools(clip)
                }
                .padding(.top, 12)
                .background(Ink.panel.ignoresSafeArea(edges: .bottom))
            }
        }
        .sheet(isPresented: $showingHelp) { HelpGuide() }
        .sheet(item: $trimming) { clip in
            TrimView(clip: clip, media: editor.store.media) { revised in
                let i = editor.index
                var next = editor.draft
                next.trim(i, to: revised)
                editor.edit(at: next.start(i)) { $0 = next }
            }
        }
        .sheet(isPresented: $editingGraphics) {
            GraphicsPanel(draft: editor.draft, frame: editor.frame, guides: $safeMargins) { items, target in
                editor.edit(at: target) { $0.graphics = items.isEmpty ? nil : items }
            }
        }
        .sheet(isPresented: $captioning) {
            CaptionPanel(draft: editor.draft, frame: editor.frame) { track, target in
                editor.edit(at: target) { $0.setCaptions(track) }
            }
        }
        .sheet(item: $grading) { clip in
            let i = editor.index
            GradePanel(clip: clip, source: editor.selectedSource, vertical: editor.draft.vertical,
                       offset: editor.frame - editor.draft.start(i)) { grade in
                editor.edit { $0.clips[i].grade = grade == Grade() ? nil : grade }
            }
        }
        .sheet(isPresented: $showMixer) {
            MixerPanel(draft: editor.draft, frame: editor.frame) { mix in
                editor.edit { $0.setMixer(mix) }
            }
        }
        .sheet(item: $mixing) { clip in
            let i = editor.index
            AudioPanel(clip: clip, limit: editor.draft.joinLimit(i)) { sound, join in
                var next = editor.draft
                next.clips[i].sound = sound == ClipSound() ? nil : sound
                next.clips[i].incoming = join
                let target = join != clip.incoming ? next.start(i) : editor.frame
                editor.edit(at: target) { $0 = next }
            }
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Menu {
                if editor.draft.allClips.contains(where: { $0.hasAudio }) {
                    Button("Audio mixer", systemImage: "slider.vertical.3") { editor.pause(); showMixer = true }
                }
                Button("Save Project to Files", systemImage: "square.and.arrow.down") { editor.saveProject() }
                Button("Open Project", systemImage: "folder") { editor.pause(); openProject = true }
                Button("New edit", systemImage: "doc.badge.plus", action: newEdit)
                Divider()
                Button("Undo", systemImage: "arrow.uturn.backward") { editor.undo() }.disabled(!editor.canUndo)
                Button("Redo", systemImage: "arrow.uturn.forward") { editor.undo(true) }.disabled(!editor.canRedo)
                Divider()
                Button("Cutkind Help", systemImage: "questionmark.circle") {
                    editor.pause()
                    showingHelp = true
                }
            } label: {
                HStack(spacing: 5) {
                    Mark()
                    Text("Cutkind").font(.headline).foregroundStyle(.white)
                    Image(systemName: "chevron.down").font(.caption2.bold()).foregroundStyle(Ink.soft)
                }.frame(minHeight: 44)
            }.accessibilityLabel("Project menu")
            Spacer(minLength: 0)
            Menu {
                Button("Portrait 9:16", systemImage: "rectangle.portrait") { editor.edit { $0.vertical = true } }
                Button("Landscape 16:9", systemImage: "rectangle") { editor.edit { $0.vertical = false } }
            } label: {
                Label(editor.draft.vertical ? "9:16" : "16:9",
                      systemImage: editor.draft.vertical ? "rectangle.portrait" : "rectangle")
                    .font(.subheadline.weight(.medium)).frame(minWidth: 62, minHeight: 44)
                    .foregroundStyle(.white)
            }.accessibilityIdentifier("aspect")
            Button { editor.export() } label: {
                HStack(spacing: 6) {
                    Text("Export")
                    Image(systemName: "arrow.up").font(.caption.bold())
                }
                .font(.subheadline.bold()).padding(.horizontal, 16).frame(minHeight: 40)
                .background(Ink.rose, in: Capsule()).foregroundStyle(Ink.canvas)
            }.frame(minHeight: 44).accessibilityIdentifier("export")
        }
        .lineLimit(1).minimumScaleFactor(0.75)
        .padding(.horizontal, 16).padding(.vertical, 5)
    }

    private var transport: some View {
        ZStack {
            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(Timeline.timecode(editor.frame)).font(.subheadline.bold())
                        .accessibilityIdentifier("playhead")
                    Text(Timeline.timecode(editor.draft.duration)).font(.caption).foregroundStyle(Ink.soft)
                        .accessibilityIdentifier("duration")
                }.monospacedDigit()
                Spacer()
                icon("Undo", "arrow.uturn.backward") { editor.undo() }.disabled(!editor.canUndo)
                icon("Redo", "arrow.uturn.forward") { editor.undo(true) }.disabled(!editor.canRedo)
            }
            HStack(spacing: 0) {
                icon("Previous frame", "backward.frame.fill") { editor.seek(editor.frame - 1) }
                Button { editor.playPause() } label: {
                    Image(systemName: editor.playing ? "pause.fill" : "play.fill")
                        .font(.title2).frame(width: 48, height: 48)
                }.accessibilityLabel(editor.playing ? "Pause" : "Play")
                icon("Next frame", "forward.frame.fill") { editor.seek(editor.frame + 1) }
            }
        }
        .foregroundStyle(.white).buttonStyle(.plain)
        .padding(.horizontal, 12).padding(.vertical, 8)
    }

    private func icon(_ title: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.body.weight(.medium)).frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }.accessibilityLabel(title)
    }

    private func selection(_ clip: Clip) -> some View {
        let index = editor.index
        let draft = editor.draft
        return HStack(spacing: 0) {
            icon("Previous clip", "chevron.left") { editor.seek(draft.start(index - 1)) }.disabled(index == 0)
            Text("Clip \(index + 1) of \(draft.clips.count)").font(.subheadline.weight(.semibold))
                .accessibilityIdentifier("selection")
            icon("Next clip", "chevron.right") { editor.seek(draft.start(index + 1)) }
                .disabled(index == draft.clips.count - 1)
            Spacer(minLength: 0)
            RhythmMenu(editor: editor)
            if draft.clips.count > 1 {
                Menu {
                    Button("Move earlier", systemImage: "arrow.left") { editor.move(by: -1) }.disabled(index == 0)
                    Button("Move later", systemImage: "arrow.right") { editor.move(by: 1) }
                        .disabled(index == draft.clips.count - 1)
                } label: {
                    Image(systemName: "arrow.left.arrow.right").frame(width: 44, height: 44)
                }.accessibilityLabel("Move clip")
            }
            Menu {
                Button("Add from Photos", systemImage: "photo.stack") { editor.pause(); photos = true }
                Button("Browse Files", systemImage: "folder") { editor.pause(); files = true }
            } label: {
                Label("Add", systemImage: "plus").font(.subheadline.bold()).padding(.horizontal, 14)
                    .frame(minHeight: 34).background(Ink.rose.opacity(0.13), in: Capsule()).frame(minHeight: 44)
            }.foregroundStyle(Ink.rose).accessibilityLabel("Add videos")
        }
        .lineLimit(1).minimumScaleFactor(0.75)
        .buttonStyle(.plain).foregroundStyle(Ink.soft).padding(.horizontal, 8)
    }

    private func tools(_ clip: Clip) -> some View {
        let i = editor.index
        return HStack(spacing: 0) {
            tool("Split", "scissors") { editor.edit { $0.split(at: editor.frame) } }.disabled(!editor.canSplit)
            tool("Trim", "timeline.selection") { editor.pause(); trimming = clip }
            tool(clip.fill ? "Fit" : "Fill", clip.fill ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right") {
                editor.edit {
                    $0.clips[i].fill.toggle()
                    $0.clips[i].framing = nil
                }
            }
            tool("Graphics", "textformat") { editor.pause(); editingGraphics = true }
            tool("Captions", "captions.bubble") { editor.pause(); captioning = true }
            tool("Color", "circle.hexagongrid.fill") { editor.pause(); grading = clip }
            tool("Audio", "waveform") { editor.pause(); mixing = clip }.disabled(!clip.hasAudio)
            tool(clip.muted ? "Unmute" : "Mute", clip.muted ? "speaker.wave.2" : "speaker.slash") {
                editor.edit { $0.clips[i].muted.toggle() }
            }.disabled(!clip.hasAudio)
            tool("Delete", "trash") { editor.edit(at: editor.draft.start(i)) { $0.remove(i) } }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 6).padding(.bottom, 4)
    }

    private func tool(_ title: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 7) {
                Image(systemName: symbol).font(.title3).frame(height: 23)
                Text(title).font(.caption.weight(.medium)).lineLimit(1).minimumScaleFactor(0.7)
            }
            .frame(maxWidth: .infinity, minHeight: 62).contentShape(Rectangle())
        }.accessibilityLabel(title)
    }
}

private struct TrimView: View {
    @Environment(\.dismiss) private var dismiss
    @State var clip: Clip
    let media: URL
    let save: (Clip) -> Void
    @State private var lastEdge = false
    @State private var image: UIImage?

    private var position: Int { clip.sourceFrame(at: lastEdge ? clip.frames - 1 : 0) }
    var body: some View {
        NavigationStack {
            VStack(spacing: 14) {
                Group {
                    if let image { Image(uiImage: image).resizable().scaledToFit() }
                    else { ProgressView() }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
                Text("Duration  " + Timeline.timecode(clip.frames)).monospacedDigit().foregroundStyle(Ink.rose)
                edge("Start", end: false)
                edge("End", end: true)
            }
            .padding().background(Ink.canvas)
            .navigationTitle("Trim clip").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Apply") { save(clip); dismiss() } }
            }
            .task(id: position) {
                let generator = AVAssetImageGenerator(asset: AVURLAsset(url: media.appending(path: clip.file)))
                generator.maximumSize = CGSize(width: 800, height: 1000)
                generator.appliesPreferredTrackTransform = true
                generator.requestedTimeToleranceAfter = .zero
                generator.requestedTimeToleranceBefore = .zero
                if let frame = try? await generator.image(at: .frame(position)), !Task.isCancelled {
                    image = UIImage(cgImage: frame.image)
                }
            }
        }
    }

    private func edge(_ title: String, end: Bool) -> some View {
        let value = end ? clip.end : clip.first
        let minimum = end ? clip.first + 1 : 0
        let maximum = end ? clip.trimLimit : clip.end - 1
        func update(_ n: Int) {
            lastEdge = end
            let bounded = max(minimum, min(maximum, n))
            clip.frames = end ? bounded - clip.first : clip.end - bounded
            if !end { clip.first = bounded }
        }
        return VStack(spacing: 2) {
            HStack {
                Text(title).font(.headline)
                Spacer()
                Text(Timeline.timecode(value)).monospacedDigit()
            }
            HStack {
                Button { update(value - 1) } label: { Image(systemName: "minus").frame(width: 44, height: 44) }
                    .disabled(value == minimum).accessibilityLabel("\(title) earlier")
                Slider(value: Binding(get: { Double(value) }, set: { update(Int($0)) }),
                       in: 0...Double(clip.trimLimit), step: 1)
                    .accessibilityLabel(title)
                Button { update(value + 1) } label: { Image(systemName: "plus").frame(width: 44, height: 44) }
                    .disabled(value == maximum).accessibilityLabel("\(title) later")
            }
        }
    }
}
