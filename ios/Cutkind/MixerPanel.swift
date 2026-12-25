// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI

struct MixerPanel: View {
    @Environment(\.dismiss) private var dismiss
    let lanes: [Int]
    let lastFrame: Int
    let save: (Mixer) -> Void
    @State private var mix: Mixer
    @State private var lane: Int
    @State private var frame: Int
    @State private var keyVolume: Int

    init(draft: Timeline, frame: Int, save: @escaping (Mixer) -> Void) {
        let value = draft.mixer ?? Mixer()
        var ids = Set((draft.audio ?? []).map { $0.lane + 1 })
        if draft.clips.contains(where: { $0.hasAudio }) { ids.insert(0) }
        ids.formUnion(value.tracks.keys)
        lanes = ids.sorted()
        lastFrame = max(0, draft.duration - 1)
        let first = lanes.first ?? 0
        self.save = save
        _mix = State(initialValue: value)
        _lane = State(initialValue: first)
        _frame = State(initialValue: frame)
        _keyVolume = State(initialValue: Int((value.tracks[first]?.automation(frame) ?? 100).rounded()))
    }

    private var track: Binding<TrackMix> {
        Binding(get: { mix.tracks[lane] ?? TrackMix() }, set: { mix.tracks[lane] = $0 })
    }

    var body: some View {
        NavigationStack {
            Form {
                trackControls
                keyControls
                Section {
                    level("Noise reduction", track.noise)
                    Toggle("Speech cleanup", isOn: track.speech)
                } header: { Text("Cleanup") } footer: {
                    Text("Reduce noise in quiet sections. Speech cleanup also compresses loud speech.")
                }
                Section {
                    level("Dialogue", $mix.dialogue)
                    level("Music", $mix.music)
                    level("Effects", $mix.effects)
                    level("Duck music by", $mix.duck)
                } header: { Text("Shared submix levels") } footer: {
                    Text("Dialogue activity lowers all tracks routed to Music.")
                }
                Button("Reset track") { track.wrappedValue = TrackMix(); keyVolume = 100 }
            }
            .onChange(of: lane) { loadKey() }
            .onChange(of: frame) { loadKey() }
            .scrollContentBackground(.hidden).background(Ink.canvas)
            .navigationTitle("Audio mixer").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Apply") { save(mix); dismiss() } }
            }
        }
    }

    private var trackControls: some View {
        Section("Track") {
            Picker("Track", selection: $lane) {
                ForEach(lanes, id: \.self) { id in
                    Text(id == 0 ? "V1 · Video sound" : "A\(id)").tag(id)
                }
            }
            Picker("Submix bus", selection: track.bus) {
                ForEach(TrackMix.Bus.allCases, id: \.self) { bus in
                    Text(bus.rawValue.capitalized).tag(bus)
                }
            }
            level("Track volume", track.volume)
            level("Fade in", track.fadeIn, max: 300)
            level("Fade out", track.fadeOut, max: 300)
        }
    }

    private var keyControls: some View {
        Section("Volume keyframes") {
            Stepper("Frame \(frame) · \(Timeline.timecode(frame))", value: $frame, in: 0...max(lastFrame, frame))
            if lastFrame > 0 {
                Slider(value: Binding(get: { Double(min(frame, lastFrame)) }, set: { frame = Int($0.rounded()) }),
                       in: 0...Double(lastFrame), step: 1).accessibilityLabel("Timeline frame")
            }
            level("Keyframe volume", $keyVolume)
            Button("Set key") {
                var keys = track.wrappedValue.keys.filter { $0.frame != frame }
                keys.append(VolumeKey(frame: frame, volume: keyVolume))
                track.wrappedValue.keys = keys.sorted { $0.frame < $1.frame }
            }
            ForEach(track.wrappedValue.keys, id: \.frame) { key in
                HStack {
                    Button("Frame \(key.frame) · \(key.volume)%") {
                        frame = key.frame
                        keyVolume = key.volume
                    }
                    Spacer()
                    Button(role: .destructive) {
                        track.wrappedValue.keys.removeAll { $0.frame == key.frame }
                    } label: { Image(systemName: "trash").accessibilityLabel("Remove key") }
                }.buttonStyle(.borderless)
            }
        }
    }

    private func loadKey() { keyVolume = Int(track.wrappedValue.automation(frame).rounded()) }

    private func level(_ title: String, _ value: Binding<Int>, max: Int = 100) -> some View {
        VStack {
            Stepper(value: value, in: 0...max) {
                HStack {
                    Text(title)
                    Spacer()
                    Text("\(value.wrappedValue)\(max == 100 ? "%" : " fr")").monospacedDigit().foregroundStyle(Ink.rose)
                }
            }
            Slider(value: Binding(get: { Double(value.wrappedValue) }, set: { value.wrappedValue = Int($0.rounded()) }),
                   in: 0...Double(max), step: 1).accessibilityLabel(title)
        }
    }
}
