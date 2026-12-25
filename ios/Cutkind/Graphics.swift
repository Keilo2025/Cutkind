// SPDX-License-Identifier: GPL-3.0-or-later
import UIKit

struct GraphicKey: Codable, Equatable {
    var frame = 0, x = 0, y = 0, scale = 100, rotation = 0, opacity = 100, width = 100, height = 100

    var valid: Bool {
        (-100...100).contains(x) && (-100...100).contains(y) && (25...400).contains(scale)
            && (-360...360).contains(rotation) && [opacity, width, height].allSatisfy { (0...100).contains($0) }
    }
}

struct Graphic: Codable, Equatable {
    enum Style: String, CaseIterable, Codable { case lower = "Lower third", title = "Title" }
    enum Mask: String, CaseIterable, Codable { case none = "None", rectangle = "Rectangle", ellipse = "Ellipse" }
    var start: Int
    var frames: Int
    var style = Style.lower
    var font = CaptionFormat.Face.system
    var text = "", detail = "", color = "#f0b4ca"
    var mask = Mask.none
    var keys = [GraphicKey()]
    var end: Int { start + frames }

    func at(_ local: Int) -> GraphicKey {
        let i = keys.firstIndex { $0.frame > local } ?? keys.count
        var pose = keys[max(0, i - 1)]
        if i > 0 && i < keys.count {
            let next = keys[i]
            func mix(_ a: Int, _ b: Int) -> Int {
                Int(floor(Double(a) + Double(b - a) * Double(local - pose.frame)
                    / Double(next.frame - pose.frame) + 0.5))
            }
            pose.x = mix(pose.x, next.x)
            pose.y = mix(pose.y, next.y)
            pose.scale = mix(pose.scale, next.scale)
            pose.rotation = mix(pose.rotation, next.rotation)
            pose.opacity = mix(pose.opacity, next.opacity)
            pose.width = mix(pose.width, next.width)
            pose.height = mix(pose.height, next.height)
        }
        pose.frame = local
        return pose
    }

    mutating func put(_ key: GraphicKey) {
        if let i = keys.firstIndex(where: { $0.frame == key.frame }) { keys[i] = key }
        else if keys.count < 5000 {
            keys.insert(key, at: keys.firstIndex { $0.frame > key.frame } ?? keys.count)
        }
    }

    func render(_ local: Int, canvas: CGSize) -> UIImage {
        let key = at(local)
        let w = canvas.width, h = canvas.height, unit = min(w, h)
        let lower = style == .lower
        let bw = lower ? min(0.8 * w, 1.12 * unit) : 0.8 * w, bh = 0.2 * unit
        let renderer = UIGraphicsImageRendererFormat()
        renderer.scale = 1
        let accent = CaptionTrack(format: CaptionFormat(textColor: color)).color(background: false)
        return UIGraphicsImageRenderer(size: canvas, format: renderer).image { output in
            let context = output.cgContext
            context.translateBy(x: (lower ? 0.1 * w + bw / 2 : w / 2) + w * CGFloat(key.x) / 100,
                                y: h * ((lower ? 0.8 : 0.5) + CGFloat(key.y) / 100))
            context.rotate(by: CGFloat(key.rotation) * .pi / 180)
            context.scaleBy(x: CGFloat(key.scale) / 100, y: CGFloat(key.scale) / 100)
            context.translateBy(x: -bw / 2, y: -bh / 2)
            let mw = bw * CGFloat(key.width) / 100, mh = bh * CGFloat(key.height) / 100
            if mask != .none && (mw == 0 || mh == 0) { return }
            if mask == .rectangle {
                context.clip(to: CGRect(x: 0, y: (bh - mh) / 2, width: mw, height: mh))
            } else if mask == .ellipse {
                UIBezierPath(ovalIn: CGRect(x: (bw - mw) / 2, y: (bh - mh) / 2, width: mw, height: mh)).addClip()
            }
            context.setAlpha(CGFloat(key.opacity) / 100)
            context.beginTransparencyLayer(auxiliaryInfo: nil)
            if lower {
                UIColor(red: 18/255, green: 17/255, blue: 24/255, alpha: 235/255).setFill()
                context.fill(CGRect(x: 0, y: 0, width: bw, height: bh))
                accent.setFill()
                context.fill(CGRect(x: 0, y: 0, width: unit * 0.012, height: bh))
            }
            func line(_ value: String, center: CGFloat, size: CGFloat, ink: UIColor, bold: Bool) {
                var face = UIFont.systemFont(ofSize: 100, weight: bold ? .bold : .regular)
                if font != .system {
                    let name = font == .mono ? (bold ? "Menlo-Bold" : "Menlo-Regular") : (bold ? "Georgia-Bold" : "Georgia")
                    face = UIFont(name: name, size: 100) ?? face
                }
                let string = NSAttributedString(string: value, attributes: [.font: face, .foregroundColor: ink])
                let pad = lower ? unit * 0.04 : 0
                let width = string.size().width
                let factor = min(size / 100, (bw - 2 * pad) / max(1, width))
                context.saveGState()
                context.translateBy(x: lower ? pad : (bw - width * factor) / 2, y: center)
                context.scaleBy(x: factor, y: factor)
                string.draw(at: CGPoint(x: 0, y: -string.size().height / 2))
                context.restoreGState()
            }
            line(text, center: bh * (detail.isEmpty ? 0.5 : 0.34), size: unit * (lower ? 0.064 : 0.083),
                 ink: lower ? .white : accent, bold: true)
            if !detail.isEmpty {
                line(detail, center: bh * 0.73, size: unit * 0.04, ink: lower ? accent : .white, bold: false)
            }
            context.endTransparencyLayer()
        }
    }
}

extension Array where Element == Graphic {
    func graphic(at frame: Int) -> Graphic? {
        var lo = 0, hi = count
        while lo < hi {
            let i = (lo + hi) / 2
            if self[i].end <= frame { lo = i + 1 } else { hi = i }
        }
        return lo < count && self[lo].start <= frame ? self[lo] : nil
    }

    func validateGraphics() throws {
        var end = 0
        for graphic in self {
            guard graphic.start >= end, graphic.start < Timeline.limit, graphic.frames > 0,
                  graphic.frames <= Timeline.limit - graphic.start, (1...5000).contains(graphic.keys.count),
                  !graphic.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  [graphic.text, graphic.detail].allSatisfy({ $0.utf16.count <= 100 &&
                      $0.rangeOfCharacter(from: CharacterSet(charactersIn: "\0\r\n")) == nil }),
                  graphic.color.range(of: #"\A#[0-9a-fA-F]{6}\z"#, options: .regularExpression) != nil else {
                throw EditError("Check graphic text, color and timing. Graphics can’t overlap.")
            }
            var previous = -1
            for key in graphic.keys {
                guard key.valid, key.frame > previous, key.frame < graphic.frames else {
                    throw EditError("Check graphic keyframes.")
                }
                previous = key.frame
            }
            end = graphic.end
        }
    }
}
