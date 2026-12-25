// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI

struct RhythmMenu: View {
    @ObservedObject var editor: Editor
    @State private var panel: Panel?

    private enum Panel: String, Identifiable {
        case speed, beats, title, adjustments
        var id: String { rawValue }
    }

    private func show(_ panel: Panel) {
        editor.pause()
        self.panel = panel
    }

    var body: some View {
        let draft = editor.draft
        let frame = editor.frame
        let marked = draft.markers?.contains(frame) == true
        Menu {
            Button("Speed & freeze", systemImage: "speedometer") { show(.speed) }
            Section("Markers") {
                if marked || (draft.markers?.count ?? 0) < 10_000 {
                    Button(marked ? "Remove marker" : "Add marker", systemImage: marked ? "bookmark.slash" : "bookmark") {
                        editor.edit { $0.toggleMarker(at: frame) }
                    }
                }
                Button("Add beats", systemImage: "metronome") { show(.beats) }
                if let nearest = draft.nearestMarker(to: frame) {
                    Button("Jump to nearest marker", systemImage: "arrow.right.to.line") { editor.seek(nearest) }
                }
                if let split = draft.nearestMarker(to: frame, split: true) {
                    Button("Split at nearest marker", systemImage: "scissors") { editor.edit(at: split) { $0.split(at: split) } }
                }
                if draft.markers != nil {
                    Button("Clear markers", systemImage: "trash", role: .destructive) { editor.edit { $0.markers = nil } }
                }
            }
            Section("Templates") {
                Button("Title styles", systemImage: "textformat.size") { show(.title) }
                Button("Adjustment layers", systemImage: "square.3.layers.3d") { show(.adjustments) }
            }
        } label: {
            Image(systemName: "metronome").frame(width: 44, height: 44)
        }
        .accessibilityLabel("Rhythm and templates")
        .sheet(item: $panel) { panel in
            switch panel {
            case .speed:
                if let clip = editor.selected {
                    let i = editor.index
                    SpeedPanel(clip: clip, offset: editor.frame - editor.draft.start(i)) { revised, offset in
                        var next = editor.draft
                        next.trim(i, to: revised)
                        editor.edit(at: next.start(i) + min(next.pictureFrames(i) - 1, offset)) { $0 = next }
                    }
                }
            case .beats:
                BeatsPanel(draft: editor.draft, frame: editor.frame) { bpm in
                    editor.edit { $0.addBeats(at: editor.frame, bpm: bpm) }
                }
            case .title:
                TitlePanel(draft: editor.draft, frame: editor.frame) { titles, at in
                    editor.edit(at: at) { $0.titles = titles.isEmpty ? nil : titles }
                }
            case .adjustments:
                LayersPanel(draft: editor.draft, frame: editor.frame) { layers, at in
                    editor.edit(at: at) { $0.adjustments = layers.isEmpty ? nil : layers }
                }
            }
        }
    }
}

struct FrameControl: View {
    let label: String
    @Binding var value: Int
    let range: ClosedRange<Int>
    var suffix = ""

    var body: some View {
        VStack {
            Stepper("\(label)  \(value)\(suffix)", value: $value, in: range)
                .monospacedDigit()
            if range.lowerBound < range.upperBound {
                Slider(value: Binding(get: { Double(value) }, set: { value = Int($0.rounded()) }),
                       in: Double(range.lowerBound)...Double(range.upperBound), step: 1)
                    .accessibilityLabel(label)
            }
        }
    }
}

private struct SpeedPanel: View {
    @Environment(\.dismiss) private var dismiss
    let clip: Clip
    let save: (Clip, Int) -> Void
    @State private var ramp: SpeedRamp
    @State private var frame: Int
    @State private var speed: Int
    @State private var hold: Int

    init(clip: Clip, offset: Int, save: @escaping (Clip, Int) -> Void) {
        self.clip = clip
        self.save = save
        let curve = clip.curve
        let local = clip.sourceFrame(at: min(clip.frames - 1, max(0, offset))) - curve.sourceStart
        _ramp = State(initialValue: curve)
        _frame = State(initialValue: local)
        _speed = State(initialValue: Int(curve.speed(at: Double(local)).rounded()))
        _hold = State(initialValue: curve.freeze?.frames ?? 30)
    }

    private var revised: Clip {
        var output = clip
        output.retime(ramp)
        return output
    }

    private var hasKey: Bool { ramp.keys.contains { $0.frame == frame } }

    private func setKey() {
        ramp.keys.removeAll { $0.frame == frame }
        ramp.keys.append(SpeedKey(frame: frame, speed: speed))
        ramp.keys.sort { $0.frame < $1.frame }
    }

    private func apply() {
        let output = revised
        let at = output.ramp?.outputOffset(at: frame) ?? ramp.sourceStart + frame
        save(output, max(0, at - output.first))
        dismiss()
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    FrameControl(label: "Source frame", value: $frame, range: 0...ramp.sourceFrames)
                        .onChange(of: frame) { _, value in speed = Int(ramp.speed(at: Double(value)).rounded()) }
                    FrameControl(label: "Speed", value: $speed, range: 25...400, suffix: "%")
                    if hasKey || ramp.keys.count < 64 {
                        Button(hasKey ? "Update speed key" : "Set speed key", action: setKey)
                    } else {
                        Text("This clip has 64 keys. Remove a key to add another.").font(.footnote)
                    }
                } header: { Text("Clip duration  \(Timeline.timecode(revised.frames))") }
                  footer: { Text("Set one key for constant speed. Set more to ramp between them. Frames count from the original trim.") }

                Section("Freeze frame") {
                    FrameControl(label: "Hold frames", value: $hold, range: 1...300)
                    if frame < ramp.sourceFrames {
                        Button("Freeze at frame \(frame)") { ramp.freeze = Freeze(frame: frame, frames: hold) }
                            .accessibilityIdentifier("freezeFrame")
                    } else {
                        Text("Choose a frame before the end to freeze.").font(.footnote)
                    }
                    if let freeze = ramp.freeze {
                        Button("Remove \(freeze.frames)-frame hold at \(freeze.frame)", role: .destructive) {
                            ramp.freeze = nil
                        }
                    }
                }
                if !ramp.keys.isEmpty {
                    Section("Speed keys") {
                        ForEach(ramp.keys, id: \.frame) { key in
                            HStack {
                                Button("Frame \(key.frame)   ·   \(key.speed)%") { frame = key.frame; speed = key.speed }
                                Spacer()
                                Button("Remove speed key", systemImage: "trash", role: .destructive) {
                                    ramp.keys.removeAll { $0.frame == key.frame }
                                }.labelStyle(.iconOnly)
                            }.buttonStyle(.borderless)
                        }
                    }
                }
                if ramp.freeze != nil || !ramp.keys.isEmpty {
                    Button("Reset timing", role: .destructive) { ramp.keys = []; ramp.freeze = nil; speed = 100; hold = 30 }
                }
            }
            .scrollContentBackground(.hidden).background(Ink.canvas)
            .navigationTitle("Speed & freeze").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Apply", action: apply).disabled(ramp == clip.curve) }
            }
        }
    }
}

private struct BeatsPanel: View {
    @Environment(\.dismiss) private var dismiss
    let draft: Timeline
    let frame: Int
    let save: (Int) -> Void
    @State private var bpm = 120

    private var count: Int? {
        var next = draft
        guard next.addBeats(at: frame, bpm: bpm) else { return nil }
        return (next.markers?.count ?? 0) - (draft.markers?.count ?? 0)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    FrameControl(label: "Tempo", value: $bpm, range: 30...300, suffix: " BPM")
                } footer: {
                    if let count {
                        Text("\(count) new markers from \(Timeline.timecode(frame)) to the end. Existing markers stay in place.")
                    } else {
                        Text("This grid exceeds 10,000 markers. Lower the tempo, start later or clear markers first.")
                            .foregroundStyle(Ink.rose)
                    }
                }
            }
            .scrollContentBackground(.hidden).background(Ink.canvas)
            .navigationTitle("Add beats").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Apply") { save(bpm); dismiss() }.disabled((count ?? 0) == 0) }
            }
        }.presentationDetents([.medium, .large])
    }
}
