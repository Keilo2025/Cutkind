// SPDX-License-Identifier: GPL-3.0-or-later
import AppKit

guard CommandLine.arguments.count == 2 else {
    fputs("Usage: swift assets/draw-icon.swift OUTPUT.icns\n", stderr)
    exit(2)
}

let palette: [UInt32] = [0x211827, 0x3d2a47, 0xf0b4ca, 0xbba8ee, 0x81c8ae]
func color(_ index: Int) -> CGColor {
    let hex = palette[index]
    return CGColor(red: CGFloat((hex >> 16) & 255) / 255,
                   green: CGFloat((hex >> 8) & 255) / 255,
                   blue: CGFloat(hex & 255) / 255, alpha: 1)
}

func makeIcon(size: Int) -> Data {
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8,
                            bytesPerRow: size * 4, space: space,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.scaleBy(x: CGFloat(size) / 1024, y: CGFloat(size) / 1024)
    let base = CGRect(x: 84, y: 84, width: 856, height: 856)
    let outline = CGPath(roundedRect: base, cornerWidth: 190, cornerHeight: 190, transform: nil)
    context.saveGState()
    context.addPath(outline)
    context.clip()
    let gradient = CGGradient(colorsSpace: space, colors: [color(1), color(0)] as CFArray,
                              locations: [0, 1])!
    context.drawLinearGradient(gradient, start: CGPoint(x: 240, y: 910),
                               end: CGPoint(x: 805, y: 150), options: [.drawsAfterEndLocation])
    context.restoreGState()

    func bar(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ angle: CGFloat, _ tint: Int) {
        context.saveGState()
        context.translateBy(x: x, y: y)
        context.rotate(by: angle * .pi / 180)
        context.setFillColor(color(tint))
        context.addPath(CGPath(roundedRect: CGRect(x: -w / 2, y: -h / 2, width: w, height: h),
                               cornerWidth: 29, cornerHeight: 29, transform: nil))
        context.fillPath()
        context.restoreGState()
    }
    bar(405, 519, 132, 404, -28, 2)
    bar(584, 599, 132, 264, -28, 3)
    bar(660, 368, 111, 111, 0, 4)
    let bitmap = NSBitmapImageRep(cgImage: context.makeImage()!)
    return bitmap.representation(using: .png, properties: [:])!
}

func component(_ kind: String, _ payload: Data) -> Data {
    var length = UInt32(payload.count + 8).bigEndian
    var data = Data(kind.utf8)
    Swift.withUnsafeBytes(of: &length) { data.append(contentsOf: $0) }
    data.append(payload)
    return data
}

let sizes = [(16, "icp4"), (32, "icp5"), (64, "icp6"), (128, "ic07"),
             (256, "ic08"), (512, "ic09"), (1024, "ic10")]
var images = Data()
for (size, kind) in sizes {
    images.append(component(kind, makeIcon(size: size)))
}
try component("icns", images).write(to: URL(fileURLWithPath: CommandLine.arguments[1]), options: .atomic)
