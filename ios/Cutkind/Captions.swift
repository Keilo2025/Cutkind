// SPDX-License-Identifier: GPL-3.0-or-later
import UIKit

struct CaptionCue: Identifiable, Codable, Equatable {
    var id = UUID()
    var start: Int
    var frames: Int
    var text: String
    var end: Int { start + frames }
}

struct CaptionFormat: Codable, Hashable {
    enum Face: String, Codable, CaseIterable { case system = "System", serif = "Serif", mono = "Mono" }
    enum Position: String, Codable, CaseIterable { case top = "Top", middle = "Middle", bottom = "Bottom" }
    enum Alignment: String, Codable, CaseIterable { case left = "Left", center = "Center", right = "Right" }
    var font = Face.system
    var size = 100
    var textColor = ""
    var background = true
    var backgroundColor = ""
    var position = Position.bottom
    var alignment = Alignment.center

    var valid: Bool {
        (50...200).contains(size) && size % 10 == 0 && [textColor, backgroundColor].allSatisfy {
            $0.isEmpty || ($0.utf8.count == 7 && $0.first == "#" && $0.dropFirst().allSatisfy { $0.isHexDigit })
        }
    }
}

struct CaptionTrack: Codable, Equatable {
    enum Preset: String, Codable, CaseIterable { case clean = "Clean", punch = "Punch" }
    var visible = true
    var preset = Preset.clean
    var format = CaptionFormat()
    var cues: [CaptionCue] = []
    var animation: Animation?

    func validate() throws {
        guard format.valid else { throw EditError("Invalid caption formatting.") }
        var ids = Set<UUID>()
        var end = 0
        for cue in cues {
            guard cue.start >= end, cue.start < Timeline.limit, cue.frames > 0,
                  cue.frames <= Timeline.limit - cue.start, ids.insert(cue.id).inserted,
                  cue.text.utf16.count <= 500, !cue.text.contains("\0"),
                  !cue.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw EditError("Check caption text and timing. Captions can’t overlap.")
            }
            end = cue.end
        }
    }

    func cue(at frame: Int) -> CaptionCue? {
        var lower = 0, upper = cues.count
        while lower < upper {
            let mid = (lower + upper) / 2
            if cues[mid].end <= frame { lower = mid + 1 } else { upper = mid }
        }
        return lower < cues.count && cues[lower].start <= frame ? cues[lower] : nil
    }

    func newCue(at frame: Int, duration: Int) -> CaptionCue? {
        guard frame >= 0, frame < duration, cue(at: frame) == nil else { return nil }
        let next = cues.first { $0.start > frame }?.start ?? duration
        return CaptionCue(start: frame, frames: min(duration, next, frame + 60) - frame, text: "")
    }

    func color(background: Bool) -> UIColor {
        let hex = background ? format.backgroundColor : format.textColor
        let punch = preset == .punch
        let fallback = background ? (punch ? 0xf0b4ca : 0x121118) : (punch ? 0x221629 : 0xffffff)
        let rgb = Int(hex.dropFirst(), radix: 16) ?? fallback
        return UIColor(red: CGFloat(rgb >> 16) / 255, green: CGFloat(rgb >> 8 & 255) / 255,
                       blue: CGFloat(rgb & 255) / 255, alpha: 1)
    }

    // Draw only the active cue. The compositor reuses it until the cue changes.
    func overlay(_ cue: CaptionCue, canvas: CGSize) -> UIImage {
        let width = canvas.width, height = canvas.height
        let maxWidth = floor(width * 0.8)
        let punch = preset == .punch
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        style.lineBreakMode = .byWordWrapping
        let base = floor(min(width / (width < height ? 19 : 34), height / 19))
        var size = max(1, (base * CGFloat(format.size) / 100).rounded())
        let limit = CGSize(width: maxWidth, height: .greatestFiniteMagnitude)
        let options: NSStringDrawingOptions = [.usesLineFragmentOrigin, .usesFontLeading]
        var bounds: CGRect
        var text: NSAttributedString
        repeat {
            var font = UIFont.systemFont(ofSize: size, weight: punch ? .bold : .semibold)
            if format.font != .system {
                let name = format.font == .mono ? "Menlo-Bold" : "Georgia-Bold"
                font = UIFont(name: name, size: size) ?? font
            }
            text = NSAttributedString(string: cue.text, attributes: [
                .font: font, .foregroundColor: color(background: false), .paragraphStyle: style
            ])
            bounds = text.boundingRect(with: limit, options: options, context: nil).integral
            if bounds.height <= height * 0.72 || size <= 1 { break }
            size = max(1, floor(size * 0.9))
        } while true
        let w = min(maxWidth, bounds.width + 2), h = bounds.height
        let x: CGFloat = switch format.alignment {
        case .left: width * 0.1
        case .center: (width - w) / 2
        case .right: width * 0.9 - w
        }
        let y: CGFloat = switch format.position {
        case .top: height * 0.14
        case .middle: (height - h) / 2
        case .bottom: height * 0.86 - h
        }
        let rect = CGRect(x: x.rounded(), y: y.rounded(), width: w, height: h)
        let renderer = UIGraphicsImageRendererFormat()
        renderer.scale = 1
        return UIGraphicsImageRenderer(size: canvas, format: renderer).image { _ in
            if format.background {
                let alpha: CGFloat = !punch && format.backgroundColor.isEmpty ? 218 / 255 : 1
                color(background: true).withAlphaComponent(alpha).setFill()
                UIBezierPath(roundedRect: rect.insetBy(dx: -size / 2, dy: -size / 4),
                             cornerRadius: size / 4).fill()
            }
            text.draw(with: rect, options: options, context: nil)
        }
    }
}
