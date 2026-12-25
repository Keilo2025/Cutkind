// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI

struct CaptionPanel: View {
    @Environment(\.dismiss) private var dismiss
    @State private var track: CaptionTrack
    @State private var cue: CaptionCue
    @State private var start: String
    @State private var end: String
    @FocusState private var focusedLine: UUID?
    let duration: Int
    let vertical: Bool
    let save: (CaptionTrack, Int) -> Void

    init(draft: Timeline, frame: Int, save: @escaping (CaptionTrack, Int) -> Void) {
        let track = draft.captions ?? CaptionTrack()
        let cue = track.cue(at: frame) ?? track.newCue(at: frame, duration: draft.duration)
            ?? CaptionCue(start: 0, frames: 1, text: "")
        _track = State(initialValue: track)
        _cue = State(initialValue: cue)
        _start = State(initialValue: String(cue.start))
        _end = State(initialValue: String(cue.end))
        duration = draft.duration
        vertical = draft.vertical
        self.save = save
    }

    private var editing: Bool { track.cues.contains { $0.id == cue.id } }
    private var otherLines: [CaptionCue] { track.cues.filter { $0.id != cue.id } }
    private var previewText: String {
        otherLines.first { $0.id == focusedLine }?.text ?? cue.text
    }

    private func validText(_ text: String) -> Bool {
        !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            text.utf16.count <= 500 && !text.contains("\0")
    }

    private var error: String? {
        if !editing && cue.text.isEmpty && !track.cues.isEmpty { return nil }
        guard validText(cue.text) else { return "Enter 1 to 500 characters." }
        guard let a = Int(start), let b = Int(end), a >= 0, b > a, b <= max(duration, cue.end) else {
            return "Choose a start and a later end within the video."
        }
        if track.cues.contains(where: { $0.id != cue.id && $0.start < b && $0.end > a }) {
            return "This caption overlaps another caption."
        }
        return nil
    }

    private func apply() {
        var result = track
        if !cue.text.isEmpty, let a = Int(start), let b = Int(end) {
            result.cues.removeAll { $0.id == cue.id }
            result.cues.append(CaptionCue(id: cue.id, start: a, frames: b - a, text: cue.text))
            result.cues.sort { $0.start < $1.start }
            save(result, a)
        } else {
            save(result, cue.start)
        }
        dismiss()
    }

    private func color(_ background: Bool) -> Binding<Color> {
        Binding(get: { Color(uiColor: track.color(background: background)) }, set: { value in
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            guard UIColor(value).getRed(&r, green: &g, blue: &b, alpha: &a) else { return }
            let rgb = [r, g, b].map { Int((min(1, max(0, $0)) * 255).rounded()) }
            let hex = String(format: "#%02x%02x%02x", rgb[0], rgb[1], rgb[2])
            if background { track.format.backgroundColor = hex } else { track.format.textColor = hex }
        })
    }

    private var appearance: some View {
        Section("All captions") {
            Toggle("Show on video", isOn: $track.visible)
            Picker("Preset", selection: $track.preset) {
                ForEach(CaptionTrack.Preset.allCases, id: \.self) { Text($0.rawValue) }
            }
            Picker("Animation", selection: Binding(get: { track.animation ?? .auto },
                    set: { track.animation = $0 == .auto ? nil : $0 })) {
                ForEach(CaptionTrack.Animation.allCases, id: \.self) { Text($0.rawValue) }
            }
            Picker("Font", selection: $track.format.font) {
                ForEach(CaptionFormat.Face.allCases, id: \.self) { Text($0.rawValue) }
            }
            Stepper("Size  \(track.format.size)%", value: $track.format.size, in: 50...200, step: 10)
            ColorPicker("Text color", selection: color(false), supportsOpacity: false)
            Toggle("Background", isOn: $track.format.background)
            if track.format.background {
                ColorPicker("Background color", selection: color(true), supportsOpacity: false)
            }
            Picker("Position", selection: $track.format.position) {
                ForEach(CaptionFormat.Position.allCases, id: \.self) { Text($0.rawValue) }
            }
            Picker("Horizontal position", selection: $track.format.alignment) {
                ForEach(CaptionFormat.Alignment.allCases, id: \.self) { Text($0.rawValue) }
            }
            Button("Reset formatting") { track.format = CaptionFormat() }
        }
    }

    private func timing(_ label: String, value: Binding<String>) -> some View {
        HStack {
            Text(label)
            TextField("Frame", text: value)
                .keyboardType(.numberPad).multilineTextAlignment(.trailing).monospacedDigit()
                .accessibilityLabel(label + " frame")
            Stepper(label, value: Binding(get: { Int(value.wrappedValue) ?? 0 },
                    set: { value.wrappedValue = String($0) }), in: 0...max(duration, cue.end))
                .labelsHidden()
        }
    }

    private var captionLines: some View {
        Section("Other captions") {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach($track.cues) { $line in
                        if line.id != cue.id {
                            HStack(alignment: .firstTextBaseline) {
                                Text(Timeline.timecode(line.start))
                                    .font(.caption.monospacedDigit()).foregroundStyle(Ink.rose)
                                TextField("Caption text", text: $line.text, axis: .vertical)
                                    .lineLimit(1...4)
                                    .focused($focusedLine, equals: line.id)
                                    .accessibilityLabel("Caption at \(Timeline.timecode(line.start))")
                                    .accessibilityIdentifier("captionLine-\(line.start)")
                            }
                            .frame(minHeight: 44)
                            if !validText(line.text) {
                                Text("Enter 1 to 500 characters.").font(.footnote).foregroundStyle(Ink.rose)
                            }
                            Divider()
                        }
                    }
                }
            }
            .frame(height: min(200, CGFloat(otherLines.count) * 56))
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Caption text", text: $cue.text, axis: .vertical)
                        .lineLimit(1...4).accessibilityIdentifier("captionText")
                        .focused($focusedLine, equals: cue.id)
                    timing("Start", value: $start)
                    timing("End", value: $end)
                    if let error, !cue.text.isEmpty || editing {
                        Text(error).font(.footnote).foregroundStyle(Ink.rose)
                    }
                } header: { Text(editing ? "Edit caption" : "Add at playhead") }
                  footer: { Text("Frames at 30 fps. The end frame is excluded.") }

                if !otherLines.isEmpty { captionLines }
                appearance
                if editing {
                    Button("Delete caption", role: .destructive) {
                        track.cues.removeAll { $0.id == cue.id }
                        save(track, cue.start)
                        dismiss()
                    }.disabled(otherLines.contains { !validText($0.text) })
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .scrollContentBackground(.hidden).background(Ink.canvas)
            .safeAreaInset(edge: .top) {
                let sample = CaptionCue(start: 0, frames: 1,
                    text: previewText.isEmpty ? "Caption preview" : String(previewText.prefix(500)))
                let canvas = vertical ? CGSize(width: 540, height: 960) : CGSize(width: 960, height: 540)
                Image(uiImage: track.overlay(sample, canvas: canvas))
                    .resizable().scaledToFit().frame(height: 132)
                    .background(LinearGradient(colors: [Ink.lilac.opacity(0.65), Ink.canvas],
                                               startPoint: .topLeading, endPoint: .bottomTrailing))
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .accessibilityLabel("Caption style preview")
                    .frame(maxWidth: .infinity).padding(.vertical, 6).background(Ink.canvas)
            }
            .navigationTitle("Captions").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Apply", action: apply)
                        .disabled(error != nil || otherLines.contains { !validText($0.text) })
                }
            }
        }
    }
}
