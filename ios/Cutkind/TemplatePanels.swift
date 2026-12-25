// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI

private struct OverlayRange: View {
    let duration: Int
    @Binding var start: Int
    @Binding var end: Int

    var body: some View {
        Section {
            FrameControl(label: "Start", value: $start, range: 0...max(duration, end) - 1)
            FrameControl(label: "End", value: $end, range: 1...max(duration, end))
        } footer: {
            if start >= end { Text("Choose an end after the start.").foregroundStyle(Ink.rose) }
            else { Text("Frames at 30 fps. The end frame is excluded.") }
        }
    }
}

struct TitlePanel: View {
    @Environment(\.dismiss) private var dismiss
    let draft: Timeline
    let frame: Int
    let save: ([Title], Int) -> Void
    @State private var title: Title
    @State private var start: Int
    @State private var end: Int

    init(draft: Timeline, frame: Int, save: @escaping ([Title], Int) -> Void) {
        self.draft = draft
        self.frame = frame
        self.save = save
        let titles = draft.titles ?? []
        let limit = min(titles.first(where: { $0.cue.start > frame })?.cue.start ?? draft.duration, draft.duration)
        let title = titles.first { ($0.cue.start..<$0.cue.end).contains(frame) }
            ?? Title(cue: CaptionCue(start: frame, frames: min(90, limit - frame), text: ""),
                     format: Title.Style.headline.format())
        _title = State(initialValue: title)
        _start = State(initialValue: title.cue.start)
        _end = State(initialValue: title.cue.end)
    }

    private var titles: [Title] { draft.titles ?? [] }
    private var others: [Title] { titles.filter { $0.id != title.id } }
    private var overlaps: Bool { others.contains { start < $0.cue.end && end > $0.cue.start } }
    private var valid: Bool {
        start < end && !overlaps && !title.cue.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            title.cue.text.utf16.count <= 500
    }
    private func apply() {
        title.cue.start = start
        title.cue.frames = end - start
        save((others + [title]).sorted { $0.cue.start < $1.cue.start }, start)
        dismiss()
    }

    private var sample: some View {
        let canvas = draft.vertical ? CGSize(width: 540, height: 960) : CGSize(width: 960, height: 540)
        let cue = CaptionCue(start: 0, frames: 1, text: title.cue.text.isEmpty ? "Your title" : String(title.cue.text.prefix(500)))
        return Image(uiImage: CaptionTrack(format: title.format).overlay(cue, canvas: canvas))
            .resizable().scaledToFit().frame(height: 135)
            .background(LinearGradient(colors: [Ink.lilac.opacity(0.65), Ink.canvas],
                                       startPoint: .topLeading, endPoint: .bottomTrailing))
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .frame(maxWidth: .infinity)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    sample
                    TextField("Title text", text: $title.cue.text, axis: .vertical)
                        .lineLimit(1...4).accessibilityIdentifier("titleText")
                    Picker("Style", selection: $title.format) {
                        ForEach(Title.Style.allCases, id: \.self) { style in
                            Text(style.rawValue).tag(style.format(captions: draft.captions?.format ?? CaptionFormat()))
                        }
                        if !Title.Style.allCases.contains(where: {
                            $0.format(captions: draft.captions?.format ?? CaptionFormat()) == title.format
                        }) {
                            Text("Saved style").tag(title.format)
                        }
                    }
                    if title.cue.text.utf16.count > 500 { Text("Use up to 500 characters.").foregroundStyle(Ink.rose) }
                }
                OverlayRange(duration: draft.duration, start: $start, end: $end)
                if overlaps { Text("This overlaps another title.").foregroundStyle(Ink.rose) }
                if others.count < titles.count {
                    Button("Delete title", role: .destructive) { save(others, frame); dismiss() }
                }
                if !others.isEmpty {
                    Section("Existing titles") {
                        ForEach(others) { item in
                            Menu {
                                Button("Edit title") { title = item; start = item.cue.start; end = item.cue.end }
                                Button("Reuse style") { title.format = item.format }
                            } label: {
                                Text("\(Timeline.timecode(item.cue.start))  \(item.cue.text)").lineLimit(1)
                            }
                        }
                    }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .scrollContentBackground(.hidden).background(Ink.canvas)
            .navigationTitle("Title styles").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Apply", action: apply).disabled(!valid) }
            }
        }
    }
}

struct LayersPanel: View {
    @Environment(\.dismiss) private var dismiss
    let draft: Timeline
    let frame: Int
    let save: ([AdjustmentLayer], Int) -> Void
    @State private var layer: AdjustmentLayer

    init(draft: Timeline, frame: Int, save: @escaping ([AdjustmentLayer], Int) -> Void) {
        self.draft = draft
        self.frame = frame
        self.save = save
        let active = draft.adjustments?.last { ($0.start..<$0.end).contains(frame) }
        _layer = State(initialValue: active ?? AdjustmentLayer(start: frame, end: min(frame + 90, draft.duration)))
    }

    private var layers: [AdjustmentLayer] { draft.adjustments ?? [] }
    private var index: Int? { layers.firstIndex { $0.id == layer.id } }

    private func apply() {
        var result = layers
        if let index { result[index] = layer } else { result.append(layer) }
        save(result, layer.start)
        dismiss()
    }

    var body: some View {
        NavigationStack {
            Form {
                Section(index == nil ? "New layer" : "Edit layer") {
                    Picker("Effect", selection: Binding(get: { layer.effect }, set: { layer.effect = $0; layer.amount = $0.defaultAmount })) {
                        ForEach(AdjustmentLayer.Effect.allCases, id: \.self) { effect in Text(effect.name) }
                    }
                    FrameControl(label: "Amount", value: $layer.amount, range: 0...100, suffix: "%")
                }
                OverlayRange(duration: draft.duration, start: $layer.start, end: $layer.end)
                if index != nil {
                    Button("Delete layer", role: .destructive) {
                        save(layers.filter { $0.id != layer.id }, frame)
                        dismiss()
                    }
                }
                if !layers.isEmpty {
                    Section("Layers in rendering order") {
                        if layers.count < 64 {
                            Button("New layer at playhead", systemImage: "plus") {
                                layer = AdjustmentLayer(start: frame, end: min(frame + 90, draft.duration))
                            }
                        }
                        ForEach(layers) { item in
                            Menu {
                                Button("Edit layer") { layer = item }
                                if layers.count < 64 {
                                    Button("Reuse at playhead") {
                                        layer = AdjustmentLayer(start: frame, end: min(frame + item.end - item.start, draft.duration),
                                                                effect: item.effect, amount: item.amount)
                                    }
                                }
                            } label: {
                                Text("\(item.effect.name) \(item.amount)%   ·   \(Timeline.timecode(item.start)) – \(Timeline.timecode(item.end))")
                                    .font(.subheadline)
                            }
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden).background(Ink.canvas)
            .navigationTitle("Adjustment layers").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Apply", action: apply).disabled(layer.start >= layer.end || (index == nil && layers.count >= 64))
                }
            }
        }
    }
}
