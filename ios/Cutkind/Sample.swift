// SPDX-License-Identifier: GPL-3.0-or-later
import AVFoundation
import UIKit

// The welcome artwork doubles as a short, locally rendered practice movie.
enum Sample {
    static let sceneFrames = Timeline.fps * 3
    static let size = CGSize(width: 540, height: 960)

    static func poster(_ scene: Int) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image {
            draw(in: $0.cgContext, scene: scene, t: 0.52)
        }
    }

    private static func draw(in c: CGContext, scene: Int, t: CGFloat) {
        let night = scene == 1
        func color(_ hex: Int, _ alpha: CGFloat = 1) -> CGColor {
            CGColor(red: CGFloat(hex >> 16) / 255, green: CGFloat(hex >> 8 & 255) / 255,
                    blue: CGFloat(hex & 255) / 255, alpha: alpha)
        }
        func wash(_ top: CGFloat, _ bottom: CGFloat, _ colors: [Int]) {
            let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                      colors: colors.map { color($0) } as CFArray, locations: nil)!
            c.drawLinearGradient(gradient, start: CGPoint(x: 0, y: top), end: CGPoint(x: 0, y: bottom),
                                 options: [.drawsAfterEndLocation])
        }
        func disc(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat, _ fill: CGColor) {
            c.setFillColor(fill)
            c.fillEllipse(in: CGRect(x: x-r, y: y-r, width: 2*r, height: 2*r))
        }
        func polygon(_ points: [(CGFloat, CGFloat)], _ fill: CGColor) {
            c.addLines(between: points.map { CGPoint(x: $0.0, y: $0.1) })
            c.closePath()
            c.setFillColor(fill)
            c.fillPath()
        }
        wash(0, 585, night ? [0x101037, 0x40377c, 0x977abe, 0xffad98] : [0x593e8b, 0xde688b, 0xff996f, 0xffdb89])
        for i in 1...66 {
            let a = CGFloat(i)
            disc(CGFloat(i*191 % 540), CGFloat(i*i*13 % 322), 0.9 + a.truncatingRemainder(dividingBy: 2),
                 color(0xfff5dd, (night ? 0.68 : 0.17) + 0.15 * sin(t * 8 + a)))
        }
        let sunX: CGFloat = night ? 177 : 328
        let sunY: CGFloat = night ? 295 - 30*t : 335 + 83*t
        let r: CGFloat = night ? 65 : 111
        for i in [1.65, 1.35, 1.13] { disc(sunX, sunY, r*i, color(0xffedba, 0.055)) }
        disc(sunX, sunY, r, color(night ? 0xfff2dd : 0xffedac))
        for layer in 0..<4 {
            let n = CGFloat(layer)
            var edge: [(CGFloat, CGFloat)] = [(-10, 600)]
            for x in stride(from: -10, through: 560, by: 10) {
                let p = CGFloat(x) + (night ? 45 : 0) + (12 + 14*n)*t
                let ridge = 64 * sin(p/113 + n*4) + 19 * cos(p/34 + n) + 6 * sin(p/7 + n*3)
                edge.append((CGFloat(x), min(577, 414 + 45*n + ridge)))
            }
            edge.append((560, 600))
            let shades = night ? [0x85629c,0x514a87,0x323168,0x222448] : [0xd56c77,0xa04f73,0x773e68,0x442b59]
            polygon(edge, color(shades[layer]))
        }
        wash(582, 960, night ? [0xa784cd,0x463c88,0x131636] : [0xffb077,0xc2547f,0x432959])
        for i in 0..<155 {
            let a = CGFloat(i)
            let d = a * 2.4
            let width = (14 + d * 0.23) * (1.1 + 0.7 * sin(a*17 + t*5))
            let x = sunX + sin(a*7 + t*6) * (13 + d*0.16)
            c.setFillColor(color(0xffefbc, (1 - d/400) * 0.72))
            c.fill(CGRect(x: x-width/2, y: 583+d, width: width, height: 1.7))
        }
        let boat = (night ? 400 : 78) + (night ? -1 : 1)*t*135
        let base = 730 + 2 * cos(t * 12)
        polygon([(boat-42,base), (boat+40,base), (boat+27,base+12), (boat-30,base+12)], color(0x211b42))
        polygon([(boat-2,base-8), (boat-2,base-113), (boat-38,base-8)], color(0xfff2cd))
        polygon([(boat+2,base-8), (boat+2,base-89), (boat+36,base-8)], color(0xffc78b))
        for side in 0...1 {
            c.saveGState()
            if side == 1 { c.translateBy(x: 540, y: 0); c.scaleBy(x: -1, y: 1) }
            for i in 0...16 {
                let x = CGFloat(i) * 17 - 50 + t * 36
                let h = 290 - x * 1.4 + 43 * sin(CGFloat(i)*48 + CGFloat(side))
                polygon([(x-44,960), (x,960-h), (x+44,960)], color(0x191631))
            }
            c.restoreGState()
        }
    }

    static func write(to url: URL) async throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: Int(size.width), AVVideoHeightKey: Int(size.height)
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: Int(size.width), kCVPixelBufferHeightKey as String: Int(size.height)
        ])
        let failure = EditError("Can’t create the sample movie. Try importing a video.")
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? failure }
        defer { if writer.status == .writing { writer.cancelWriting() } }
        writer.startSession(atSourceTime: .zero)
        guard let pool = adaptor.pixelBufferPool else { throw failure }
        for frame in 0..<(sceneFrames * 2) {
            try Task.checkCancellation()
            while !input.isReadyForMoreMediaData {
                guard writer.status == .writing else { throw writer.error ?? failure }
                try await Task.sleep(for: .milliseconds(5))
            }
            var buffer: CVPixelBuffer?
            guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer) == kCVReturnSuccess, let buffer else {
                throw failure
            }
            try autoreleasepool {
                CVPixelBufferLockBaseAddress(buffer, [])
                defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
                let flags = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.noneSkipFirst.rawValue
                guard let c = CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: Int(size.width),
                                        height: Int(size.height), bitsPerComponent: 8,
                                        bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
                                        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: flags) else { throw failure }
                c.translateBy(x: 0, y: size.height)
                c.scaleBy(x: 1, y: -1)
                draw(in: c, scene: frame / sceneFrames, t: CGFloat(frame % sceneFrames) / CGFloat(sceneFrames))
            }
            guard adaptor.append(buffer, withPresentationTime: .frame(frame)) else { throw writer.error ?? failure }
        }
        input.markAsFinished()
        writer.endSession(atSourceTime: .frame(sceneFrames * 2))
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? failure }
    }
}
