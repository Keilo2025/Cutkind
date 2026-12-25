// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI

struct SafeGuides: View {
    var body: some View {
        GeometryReader { proxy in
            ForEach([0.9, 0.8], id: \.self) { fraction in
                Rectangle().strokeBorder(fraction == 0.9 ? Color.white.opacity(0.75) : Ink.rose, lineWidth: 1)
                    .frame(width: proxy.size.width * fraction, height: proxy.size.height * fraction)
                    .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
            }
        }
        .allowsHitTesting(false).accessibilityHidden(true)
    }
}

struct GraphicsPanel: View {
    @Environment(\.dismiss) private var dismiss
    @Binding var guides: Bool
    @State private var graphic: Graphic
    @State private var local: Int
    @State private var start: String
    @State private var length: String
    let original: Graphic?
    let others: [Graphic]
    let duration: Int
    let canvas: CGSize
    let save: ([Graphic], Int) -> Void

    init(draft: Timeline, frame: Int, guides: Binding<Bool>, save: @escaping ([Graphic], Int) -> Void) {
        let graphics = draft.graphics ?? []
        let position = max(0, min(frame, draft.duration - 1))
        let item = graphics.graphic(at: position)
        let next = graphics.first { $0.start > position }?.start ?? draft.duration
        let initial = item ?? Graphic(start: position, frames: min(90, min(next, draft.duration) - position))
        original = item
        others = graphics.filter { $0.start != item?.start }
        duration = max(draft.duration, initial.end)
        canvas = draft.vertical ? CGSize(width: 360, height: 640) : CGSize(width: 640, height: 360)
        _graphic = State(initialValue: initial)
        _local = State(initialValue: position - initial.start)
        _start = State(initialValue: String(initial.start))
        _length = State(initialValue: String(initial.frames))
        _guides = guides
        self.save = save
    }

    private var keyed: Bool { graphic.keys.contains { $0.frame == local } }
    private var problem: String? {
        if graphic.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "Enter a name or title." }
        if [graphic.text, graphic.detail].contains(where: { $0.utf16.count > 100 }) {
            return "Use up to 100 characters per line."
        }
        guard let a = Int(start), a >= 0, a < duration,
              let n = Int(length), n > 0, n <= duration - a else { return "Keep the graphic inside the video." }
        if n <= (graphic.keys.last?.frame ?? 0) { return "Length must include the last key." }
        if others.contains(where: { $0.start < a + n && $0.end > a }) { return "Graphics can’t overlap." }
        return nil
    }

    private func parameter(_ name: String, _ field: WritableKeyPath<GraphicKey, Int>,
                           _ range: ClosedRange<Int> = 0...100) -> some View {
        let binding = Binding<Int>(get: { graphic.at(local)[keyPath: field] }, set: { value in
            var key = graphic.at(local)
            key[keyPath: field] = value
            graphic.put(key)
        })
        return HStack {
            Text(name).font(.subheadline).frame(minWidth: 68, alignment: .leading)
            Slider(value: Binding(get: { Double(binding.wrappedValue) }, set: { binding.wrappedValue = Int($0) }),
                   in: Double(range.lowerBound)...Double(range.upperBound), step: 1)
                .accessibilityLabel(name)
            Text("\(binding.wrappedValue)").monospacedDigit().font(.footnote)
            Stepper(name, value: binding, in: range).labelsHidden()
        }
    }

    private var motion: some View {
        Section {
            Stepper("Frame  \(local) / \(graphic.frames - 1)", value: $local, in: 0...(graphic.frames - 1))
            if graphic.frames > 1 {
                Slider(value: Binding(get: { Double(local) }, set: { local = Int($0) }),
                       in: 0...Double(graphic.frames - 1), step: 1).accessibilityLabel("Graphic frame")
            }
            HStack {
                Button("Previous") { local = graphic.keys.last { $0.frame < local }?.frame ?? local }
                    .disabled(graphic.keys[0].frame >= local)
                Spacer()
                Button(keyed ? "Remove key" : "Add key") {
                    if keyed { graphic.keys.removeAll { $0.frame == local } }
                    else { graphic.put(graphic.at(local)) }
                }.disabled(keyed ? graphic.keys.count == 1 : graphic.keys.count == 5000)
                Spacer()
                Button("Next") { local = graphic.keys.first { $0.frame > local }?.frame ?? local }
                    .disabled(graphic.keys.last!.frame <= local)
            }.buttonStyle(.borderless)
            parameter("X (%)", \.x, -100...100)
            parameter("Y (%)", \.y, -100...100)
            parameter("Scale (%)", \.scale, 25...400)
            parameter("Rotation (°)", \.rotation, -360...360)
            parameter("Opacity (%)", \.opacity)
            Picker("Mask", selection: $graphic.mask) {
                ForEach(Graphic.Mask.allCases, id: \.self) { Text($0.rawValue) }
            }
            if graphic.mask != .none {
                parameter("Width (%)", \.width)
                parameter("Height (%)", \.height)
            }
        } header: { Text("Motion · \(graphic.keys.count) keys") }
          footer: { Text("Changing a value sets a key at this frame. Values change linearly between keys.") }
    }

    private var preview: some View {
        var sample = graphic
        if sample.text.isEmpty { sample.text = sample.style.rawValue }
        return Image(uiImage: sample.render(local, canvas: canvas))
            .resizable().scaledToFit().frame(height: 136)
            .background(LinearGradient(colors: [Ink.lilac.opacity(0.65), Ink.canvas],
                                       startPoint: .topLeading, endPoint: .bottomTrailing))
            .overlay { if guides { SafeGuides() } }
            .accessibilityLabel("Graphic preview")
            .frame(maxWidth: .infinity).padding(.vertical, 6).background(Ink.canvas)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Style", selection: $graphic.style) {
                        ForEach(Graphic.Style.allCases, id: \.self) { Text($0.rawValue) }
                    }.pickerStyle(.segmented)
                    TextField("Name or title", text: $graphic.text).accessibilityIdentifier("graphicText")
                    TextField("Second line (optional)", text: $graphic.detail)
                    Picker("Font", selection: $graphic.font) {
                        ForEach(CaptionFormat.Face.allCases, id: \.self) { Text($0.rawValue) }
                    }
                    Picker("Accent", selection: $graphic.color) {
                        Text("Rose").tag("#f0b4ca")
                        Text("Mint").tag("#80cfb3")
                        Text("Blue").tag("#69baff")
                        Text("Yellow").tag("#ffdc40")
                        Text("White").tag("#ffffff")
                    }
                    Toggle("Safe margins", isOn: $guides)
                } footer: { Text("Preview only · 5% action, 10% title") }
                Section("Timing · 30 fps") {
                    LabeledContent("Start") { TextField("Start", text: $start).multilineTextAlignment(.trailing) }
                    LabeledContent("Length") { TextField("Length", text: $length).multilineTextAlignment(.trailing) }
                        .onChange(of: length) { _, value in
                            if let n = Int(value), n > graphic.keys.last!.frame, n <= duration {
                                local = min(local, n - 1)
                                graphic.frames = n
                            }
                        }
                    if let problem { Text(problem).font(.footnote).foregroundStyle(Ink.rose) }
                }.keyboardType(.numberPad)
                motion
                if let original {
                    Button("Delete graphic", role: .destructive) { save(others, original.start); dismiss() }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .scrollContentBackground(.hidden).background(Ink.canvas)
            .safeAreaInset(edge: .top) { preview }
            .navigationTitle("Motion graphics").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Apply") {
                        guard let a = Int(start), let n = Int(length) else { return }
                        var item = graphic
                        item.start = a
                        item.frames = n
                        save((others + [item]).sorted { $0.start < $1.start }, a + min(local, n - 1))
                        dismiss()
                    }.disabled(problem != nil)
                }
            }
        }
    }
}
