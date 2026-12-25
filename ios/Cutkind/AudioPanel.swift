// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI

struct AudioPanel: View {
    @Environment(\.dismiss) private var dismiss
    let clip: Clip
    let limit: Int
    let detached: Bool
    let save: (ClipSound, AudioJoin?) -> Void
    @State private var sound: ClipSound
    @State private var style: AudioJoin.Style?
    @State private var overlap: Int

    init(clip: Clip, limit: Int, detached: Bool = false, save: @escaping (ClipSound, AudioJoin?) -> Void) {
        self.clip = clip
        self.limit = limit
        self.detached = detached
        self.save = save
        _sound = State(initialValue: clip.sound ?? ClipSound())
        _style = State(initialValue: clip.incoming?.style)
        _overlap = State(initialValue: clip.incoming?.frames ?? min(15, limit))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if clip.muted { Label("Unmute this clip to hear your edits.", systemImage: "speaker.slash") }
                    percent("Volume", $sound.volume, maximum: ClipSound.maxVolume)
                    duration("Fade in", $sound.fadeIn, 0...clip.frames)
                    duration("Fade out", $sound.fadeOut, 0...clip.frames)
                } header: { Text("Clip sound") }
                Section("Sound effect") {
                    Picker("Effect", selection: $sound.effect) {
                        ForEach(ClipSound.Effect.allCases, id: \.self) { effect in
                            Text(effect.rawValue.capitalized).tag(effect)
                        }
                    }
                    if sound.effect != .none { percent("Amount", $sound.amount) }
                }
                Section {
                    if clip.incoming?.style.isPicture == true {
                        Text("Change the picture transition on the timeline.")
                    } else if limit >= 2 {
                        Picker("Transition", selection: $style) {
                            Text("None").tag(nil as AudioJoin.Style?)
                            ForEach(AudioJoin.Style.audio, id: \.self) { option in
                                Text(option.title).tag(Optional(option))
                            }
                        }
                        if style != nil { duration("Overlap", $overlap, 2...limit) }
                    } else {
                        Text("Select the second of two clips with audio. Each needs at least three free frames.")
                            .foregroundStyle(Ink.soft)
                    }
                } header: { Text("From previous clip") } footer: {
                    if detached && style != nil {
                        Text("Only this audio track shifts by the overlap.")
                    } else if style != nil && style?.isPicture != true {
                        Text("The picture cuts earlier while the sounds overlap. This shortens the sequence by \(seconds(overlap)).")
                    }
                }
                Button("Reset audio") {
                    sound = ClipSound()
                    if clip.incoming?.style.isPicture != true { style = nil }
                    overlap = min(15, limit)
                }
            }
            .scrollContentBackground(.hidden).background(Ink.canvas)
            .navigationTitle("Audio").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Apply") {
                        save(sound, style.map { AudioJoin(style: $0, frames: overlap) })
                        dismiss()
                    }
                }
            }
        }
    }

    private func seconds(_ frames: Int) -> String {
        String(format: "%.2f s", Double(frames) / Double(Timeline.fps))
    }

    private func percent(_ name: String, _ value: Binding<Int>, maximum: Int = 100) -> some View {
        VStack {
            HStack { Text(name); Spacer(); Text("\(value.wrappedValue)%").monospacedDigit().foregroundStyle(Ink.rose) }
            Slider(value: Binding(get: { Double(value.wrappedValue) }, set: { value.wrappedValue = Int($0.rounded()) }),
                   in: 0...Double(maximum), step: 1).accessibilityLabel(name)
        }
    }

    private func duration(_ name: String, _ value: Binding<Int>, _ range: ClosedRange<Int>) -> some View {
        VStack {
            Stepper(value: value, in: range) {
                HStack {
                    Text(name)
                    Spacer()
                    Text(seconds(value.wrappedValue)).monospacedDigit().foregroundStyle(Ink.rose)
                }
            }
            .accessibilityLabel(name)
            if range.lowerBound < range.upperBound {
                Slider(value: Binding(get: { Double(value.wrappedValue) }, set: { value.wrappedValue = Int($0.rounded()) }),
                       in: Double(range.lowerBound)...Double(range.upperBound), step: 1)
                    .accessibilityLabel(name).accessibilityValue(seconds(value.wrappedValue))
            }
        }
    }
}
