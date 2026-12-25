// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI
import UniformTypeIdentifiers
import CoreImage

struct GradePanel: View {
    @Environment(\.dismiss) private var dismiss
    let clip: Clip
    let source: Movie.Source?
    let vertical: Bool
    let offset: Int
    let save: (Grade) -> Void
    @State private var grade: Grade
    @State private var picking = false
    @State private var waveform = false
    @State private var problem: String?
    @State private var frame: CGImage?
    @State private var sample: GradeSample?

    init(clip: Clip, source: Movie.Source?, vertical: Bool, offset: Int, save: @escaping (Grade) -> Void) {
        self.clip = clip
        self.source = source
        self.vertical = vertical
        self.offset = offset
        self.save = save
        _grade = State(initialValue: clip.grade ?? Grade())
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 8) {
                if let sample {
                    HStack {
                        Image(decorative: sample.image, scale: 1).resizable().scaledToFit()
                        VStack {
                            Picker("Scope", selection: $waveform) {
                                Text("RGB histogram").tag(false)
                                Text("Luma waveform").tag(true)
                            }.font(.caption)
                            Image(decorative: waveform ? sample.wave : sample.histogram, scale: 1)
                                .resizable().interpolation(.none)
                        }.frame(maxWidth: 200)
                    }.frame(height: 134).padding(.horizontal)
                } else if problem == nil { ProgressView() }
                Form {
                    Section {
                        HStack {
                            Spacer()
                            GradeWheel(grade: $grade, balance: false)
                            Spacer()
                            GradeWheel(grade: $grade, balance: true)
                            Spacer()
                        }
                        slider("Exposure", $grade.ev, -30...30, stops: true)
                        slider("Temperature", $grade.temperature, -100...100)
                        slider("Tint", $grade.tint, -100...100)
                    }
                    Section("3D LUT") {
                        Button("Import LUT", systemImage: "folder") { picking = true }
                        if let cube = grade.lut {
                            Text(cube.name).lineLimit(1).truncationMode(.middle)
                            slider("LUT mix", $grade.intensity)
                            Button("Remove LUT") { grade.lut = nil; grade.intensity = 100 }
                        }
                    }
                    Section {
                        Picker("Tonal range", selection: $grade.target) {
                            Text("All").tag(0)
                            Text("Shadows").tag(1)
                            Text("Midtones").tag(2)
                            Text("Highlights").tag(3)
                        }
                        Picker("Mask", selection: $grade.mask) {
                            Text("None").tag(0)
                            Text("Ellipse").tag(1)
                            Text("Rectangle").tag(2)
                        }
                        if grade.mask != 0 {
                            slider("Center X", $grade.centerX)
                            slider("Center Y", $grade.centerY)
                            slider("Width", $grade.width, 1...100)
                            slider("Height", $grade.height, 1...100)
                            slider("Feather", $grade.feather)
                            Toggle("Invert mask", isOn: $grade.invert)
                        }
                    }
                    Button("Reset color") { grade = Grade() }
                }.scrollContentBackground(.hidden)
            }
            .background(Ink.canvas)
            .navigationTitle("Color correction & grading").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Apply") { save(grade); dismiss() } }
            }
            .task {
                do {
                    guard let source else { throw EditError("Frame unavailable.") }
                    frame = try await source.image(offset: min(clip.frames - 1, max(0, offset)))
                } catch { problem = error.localizedDescription }
            }
            .task(id: frame == nil ? nil : grade) {
                guard let frame else { return }
                do {
                    try await Task.sleep(for: .milliseconds(30))
                    let result = try await GradeSample.make(frame, clip: clip, grade: grade, vertical: vertical)
                    if !Task.isCancelled { sample = result }
                } catch { if !Task.isCancelled { problem = error.localizedDescription } }
            }
            .fileImporter(isPresented: $picking, allowedContentTypes: [.data]) { choice in
                Task {
                    do { grade.lut = try await ColorCube.load(choice.get()) }
                    catch { problem = error.localizedDescription }
                }
            }
            .alert("Color", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
                Button("OK") { problem = nil }
            } message: { Text(problem ?? "") }
        }
    }

    private func slider(_ label: String, _ value: Binding<Int>, _ range: ClosedRange<Int> = 0...100,
                        stops: Bool = false) -> some View {
        VStack {
            HStack {
                Text(label)
                Spacer()
                Text(stops ? String(format: "%.1f EV", Double(value.wrappedValue)/10) : String(value.wrappedValue))
                    .monospacedDigit().foregroundStyle(Ink.rose)
            }
            Slider(value: Binding(get: { Double(value.wrappedValue) }, set: { value.wrappedValue = Int($0.rounded()) }),
                   in: Double(range.lowerBound)...Double(range.upperBound), step: 1).accessibilityLabel(label)
        }
    }
}

private struct GradeWheel: View {
    @Binding var grade: Grade
    let balance: Bool
    var body: some View {
        let angle = (Double(grade.ev) / 40 - 0.5) * .pi
        let colors: [Color] = balance ? [.orange, .green, .blue, .pink, .orange] : [.white, .gray, .black, .gray, .white]
        ZStack {
            Circle().stroke(AngularGradient(colors: colors, center: .center, startAngle: .degrees(0),
                                           endAngle: .degrees(360)), lineWidth: 12)
            Circle().fill(Ink.canvas).stroke(.white, lineWidth: 2).frame(width: 12, height: 12)
                .offset(x: balance ? Double(grade.temperature) * 0.43 : cos(angle) * 43,
                        y: balance ? -Double(grade.tint) * 0.43 : sin(angle) * 43)
        }
        .frame(width: 86, height: 86).padding(8).contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0).onChanged { touch in
            let x = touch.location.x - 51, y = touch.location.y - 51
            if balance {
                grade.temperature = Int(max(-100, min(100, x / 0.43)).rounded())
                grade.tint = Int(max(-100, min(100, -y / 0.43)).rounded())
            } else if hypot(x, y) > 10 {
                grade.ev = Int(max(-30, min(30, atan2(x, -y) * 40 / .pi)).rounded())
            }
        })
        .overlay(alignment: .bottom) {
            Text(balance ? "White balance" : "Exposure (EV)").font(.caption)
                .foregroundStyle(Ink.soft).offset(y: 18)
        }
        .padding(.bottom, 18)
        .accessibilityHidden(true)
    }
}

struct GradeSample {
    let image: CGImage, histogram: CGImage, wave: CGImage

    static func make(_ frame: CGImage, clip: Clip, grade: Grade, vertical: Bool) async throws -> Self {
        let size = vertical ? CGSize(width: 216, height: 384) : CGSize(width: 384, height: 216)
        let source = GradeRenderer.source(frame)
        let rect = (clip.framing ?? Framing()).rect(source: source.extent.size, canvas: size, fill: clip.fill)
        let scale = rect.width / source.extent.width
        let input = source.transformed(by: CGAffineTransform(a: scale, b: 0, c: 0, d: scale, tx: rect.minX,
                                                               ty: size.height - rect.maxY)).composited(over: CIImage(color: .black))
        let output = try GradeRenderer(grade).apply(input, size: size)
        let w = Int(size.width), h = Int(size.height)
        let error = EditError("Couldn’t read the graded frame.")
        func bitmap(_ width: Int, _ height: Int) throws -> CGContext {
            guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                bytesPerRow: 4 * width, space: GradeRenderer.space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
                else { throw error }
            return context
        }
        let canvas = try bitmap(w, h), wave = try bitmap(256, 100), histogram = try bitmap(256, 100)
        guard let pixels = canvas.data?.assumingMemoryBound(to: UInt8.self),
              let trace = wave.data?.assumingMemoryBound(to: UInt8.self),
              let bars = histogram.data?.assumingMemoryBound(to: UInt8.self) else { throw error }
        GradeRenderer.context.render(output, toBitmap: pixels, rowBytes: w * 4, bounds: output.extent,
                                     format: .RGBA8, colorSpace: GradeRenderer.space)
        var counts = [Int](repeating: 0, count: 768)
        for i in 0..<(w * h) {
            let p = pixels.advanced(by: 4 * i)
            for c in 0...2 { counts[3 * Int(p[c]) + c] += 1 }
            let y = (0.2126 * Double(p[0]) + 0.7152 * Double(p[1]) + 0.0722 * Double(p[2])) / 255
            let index = ((99 - Int((99*y).rounded())) * 256 + (i % w) * 256 / w) * 4
            trace[index] = 130; trace[index+1] = 230; trace[index+2] = 212; trace[index+3] = 255
        }
        let maxValue = log1p(Double(counts.max() ?? 1))
        for (i, count) in counts.enumerated() {
            let height = Int(ceil(log1p(Double(count)) / maxValue * 100))
            for y in 0..<min(100, height) {
                let index = ((99-y) * 256 + i/3) * 4
                bars[index + i%3] = 240; bars[index+3] = 255
            }
        }
        guard let image = GradeRenderer.context.createCGImage(output, from: output.extent),
              let histogramImage = histogram.makeImage(), let waveImage = wave.makeImage() else { throw error }
        return Self(image: image, histogram: histogramImage, wave: waveImage)
    }
}
