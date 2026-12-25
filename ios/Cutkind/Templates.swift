// SPDX-License-Identifier: GPL-3.0-or-later
import CoreImage

struct Title: Identifiable, Equatable, Codable {
    enum Style: String, CaseIterable {
        case headline = "Headline", lowerThird = "Lower third", editorial = "Editorial", captions = "Caption format"

        func format(captions: CaptionFormat = CaptionFormat()) -> CaptionFormat {
            switch self {
            case .headline: CaptionFormat(size: 160, background: false, position: .middle)
            case .lowerThird: CaptionFormat(size: 110, alignment: .left)
            case .editorial: CaptionFormat(font: .serif, size: 140, textColor: "#ffe59a", background: false, position: .top)
            case .captions: captions
            }
        }
    }
    var cue: CaptionCue
    var format: CaptionFormat
    var id: UUID { cue.id }
}

struct AdjustmentLayer: Identifiable, Equatable, Codable {
    enum Effect: String, Codable, CaseIterable {
        case mono, sepia, invert
        var name: String {
            switch self {
            case .mono: "Black & white"
            case .sepia: "Sepia"
            case .invert: "Negative"
            }
        }
        var defaultAmount: Int { self == .sepia ? 85 : 100 }
    }
    var id = UUID()
    var start: Int
    var end: Int
    var effect: Effect = .mono
    var amount = 100

    func apply(to frame: CIImage) -> CIImage {
        guard amount != 0 else { return frame }
        let mix = CGFloat(amount) / 100
        let inverse = effect == .invert
        let sepia = effect == .sepia
        let retained = inverse ? 1 - 2 * mix : 1 - mix
        func channel(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ factor: CGFloat = 1) -> CIVector {
            let y = inverse ? 0 : mix * factor
            return CIVector(x: retained * r + y * 0.2126, y: retained * g + y * 0.7152,
                            z: retained * b + y * 0.0722, w: 0)
        }
        let bias = inverse ? CIVector(x: mix, y: mix, z: mix, w: 0)
            : CIVector(x: sepia ? 18 * mix / 255 : 0, y: sepia ? 6 * mix / 255 : 0, z: 0, w: 0)
        return frame.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": channel(1, 0, 0, sepia ? 1.15 : 1),
            "inputGVector": channel(0, 1, 0),
            "inputBVector": channel(0, 0, 1, sepia ? 0.78 : 1),
            "inputBiasVector": bias
        ]).applyingFilter("CIColorClamp")
    }
}

extension CaptionTrack {
    enum Animation: String, CaseIterable, Codable {
        case auto = "Auto", none = "None", fade = "Fade", pop = "Pop"
    }

    func alpha(for cue: CaptionCue, at frame: Int, duration: Int) -> CGFloat {
        let length = min(cue.end, duration) - cue.start
        let offset = frame - cue.start
        guard offset >= 0, offset < length else { return 0 }
        switch animation ?? .auto {
        case .fade:
            let ramp = min(6, (length - 1) / 2)
            return ramp == 0 ? 1 : min(1, CGFloat(min(offset, length - 1 - offset)) / CGFloat(ramp))
        case .pop, .auto:
            guard animation == .pop || preset == .punch else { return 1 }
            return length >= 6 && offset < 4 ? 0.3 + 0.7 * CGFloat(offset) / 4 : 1
        default: return 1
        }
    }
}

struct Templates {
    let titles: [Title]
    let layers: [AdjustmentLayer]
    var graphics: [Graphic] = []

    func title(at frame: Int) -> Title? {
        var lower = 0, upper = titles.count
        while lower < upper {
            let mid = (lower + upper) / 2
            if titles[mid].cue.end <= frame { lower = mid + 1 } else { upper = mid }
        }
        return lower < titles.count && titles[lower].cue.start <= frame ? titles[lower] : nil
    }
}

// Keep separate single-image caches for simultaneous titles and captions.
final class TextOverlay {
    private let lock = NSLock()
    private var cached: (id: UUID, size: CGSize, image: CIImage)?

    func draw(track: CaptionTrack, cue: CaptionCue, size: CGSize, alpha: CGFloat = 1) -> CIImage? {
        guard alpha > 0 else { return nil }
        lock.lock()
        defer { lock.unlock() }
        if cached?.id != cue.id || cached?.size != size {
            guard let bitmap = track.overlay(cue, canvas: size).cgImage else { return nil }
            cached = (cue.id, size, CIImage(cgImage: bitmap))
        }
        guard let image = cached?.image else { return nil }
        if alpha == 1 { return image }
        return image.applyingFilter("CIColorMatrix", parameters: [
            "inputAVector": CIVector(x: 0, y: 0, z: 0, w: alpha)
        ])
    }
}
