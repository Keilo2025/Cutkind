// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import CoreImage

struct ColorCube: Codable, Equatable {
    let name: String
    let size: Int
    let rgb: Data

    var valid: Bool {
        (2...65).contains(size) && rgb.count == 3 * size * size * size && (1...255).contains(name.utf16.count)
    }

    static func load(_ url: URL) async throws -> Self {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        return try parse(handle.read(upToCount: 16 * 1024 * 1024 + 1) ?? Data(), name: url.lastPathComponent)
    }

    static func parse(_ data: Data, name: String) throws -> Self {
        let error = EditError("Choose a valid 2–65 point 3D .cube with a 0–1 domain, up to 16 MB.")
        guard data.count <= 16 * 1024 * 1024, let text = String(data: data, encoding: .utf8) else { throw error }
        var n = 0, samples = Data()
        for line in text.split(whereSeparator: \.isNewline) {
            let parts = line.prefix { $0 != "#" }.split(whereSeparator: \.isWhitespace)
            guard let first = parts.first, first != "TITLE" else { continue }
            if first == "LUT_3D_SIZE" {
                guard n == 0, parts.count == 2, let size = Int(parts[1]), (2...65).contains(size) else { throw error }
                n = size
                samples.reserveCapacity(n * n * n * 3)
            } else if first == "DOMAIN_MIN" || first == "DOMAIN_MAX" {
                let expected: Double = first == "DOMAIN_MIN" ? 0 : 1
                guard parts.count == 4, parts.dropFirst().allSatisfy({ Double($0) == expected }) else { throw error }
            } else {
                guard parts.count == 3, samples.count < n * n * n * 3 else { throw error }
                for item in parts {
                    guard let v = Double(item), v.isFinite else { throw error }
                    samples.append(UInt8((min(1, max(0, v)) * 255).rounded()))
                }
            }
        }
        let cube = ColorCube(name: name, size: n, rgb: samples)
        guard cube.valid else { throw error }
        return cube
    }

    // CIColorCube expects red-fastest, premultiplied floating point RGBA.
    var rgba: Data {
        var floats = [Float]()
        floats.reserveCapacity(size * size * size * 4)
        for (i, byte) in rgb.enumerated() {
            floats.append(Float(byte) / 255)
            if i % 3 == 2 { floats.append(1) }
        }
        return floats.withUnsafeBytes { Data($0) }
    }
}

struct Grade: Codable, Equatable {
    var ev = 0, temperature = 0, tint = 0, intensity = 100
    var target = 0, mask = 0, centerX = 50, centerY = 50, width = 50, height = 50, feather = 20
    var invert = false
    var lut: ColorCube?

    var valid: Bool {
        (-30...30).contains(ev) && (-100...100).contains(temperature) && (-100...100).contains(tint)
            && (0...3).contains(target) && (0...2).contains(mask)
            && (1...100).contains(width) && (1...100).contains(height)
            && [centerX, centerY, feather, intensity].allSatisfy { (0...100).contains($0) }
            && (lut?.valid ?? true)
    }
}

// Work on the decoded SDR channel values, as on desktop. AVFoundation can
// tag the same BGRA samples with different profiles. Use one interpretation
// on input and output so a display conversion never changes LUT coordinates.
struct GradeRenderer {
    static let space = CGColorSpace(name: CGColorSpace.sRGB)!
    static let context = CIContext(options: [.workingColorSpace: space, .cacheIntermediates: false])
    static func source(_ frame: CGImage) -> CIImage {
        CIImage(cgImage: frame, options: [.colorSpace: space])
    }
    static func source(_ frame: CVPixelBuffer) -> CIImage {
        CIImage(cvPixelBuffer: frame, options: [.colorSpace: space])
    }
    let grade: Grade
    private let cube: Data?
    init(_ grade: Grade) {
        self.grade = grade
        cube = grade.lut?.rgba
    }

    // Build a grayscale matte in output coordinates. Core Image's origin is
    // bottom left, while the controls use percentages from the top left.
    private func spatialMask(_ size: CGSize) throws -> CIImage {
        let x = size.width * CGFloat(grade.centerX) / 100
        let y = size.height * CGFloat(100 - grade.centerY) / 100
        let rx = size.width * CGFloat(grade.width) / 200
        let ry = size.height * CGFloat(grade.height) / 200
        let inside = 1 - max(0.00001, CGFloat(grade.feather) / 100)
        func ramp(_ name: String, _ arguments: [String: Any]) throws -> CIImage {
            var parameters = arguments
            parameters["inputColor0"] = CIColor.white
            parameters["inputColor1"] = CIColor.black
            guard let image = CIFilter(name: name, parameters: parameters)?.outputImage else {
                throw EditError("Couldn’t render the color mask.")
            }
            return image
        }
        let matte: CIImage
        if grade.mask == 1 {
            let circle = try ramp("CIRadialGradient", [
                "inputCenter": CIVector(x: x, y: y * rx / ry),
                "inputRadius0": rx * inside, "inputRadius1": rx
            ])
            matte = circle.transformed(by: CGAffineTransform(scaleX: 1, y: ry / rx))
        } else {
            func edge(_ dx: CGFloat, _ dy: CGFloat) throws -> CIImage {
                try ramp("CILinearGradient", [
                    "inputPoint0": CIVector(x: x + inside*dx, y: y + inside*dy),
                    "inputPoint1": CIVector(x: x + dx, y: y + dy)
                ])
            }
            matte = try [edge(rx, 0), edge(-rx, 0), edge(0, ry)].reduce(edge(0, -ry)) {
                $0.applyingFilter("CIMinimumCompositing", parameters: [kCIInputBackgroundImageKey: $1])
            }
        }
        return grade.invert ? matte.applyingFilter("CIColorInvert") : matte
    }

    private func tonalMask(_ image: CIImage) -> CIImage {
        // A pair of clamped ramps meets at 50% luma for midtones.
        func ramp(_ slope: CGFloat, _ bias: CGFloat) -> CIImage {
            let luma = CIVector(x: slope*0.2126, y: slope*0.7152, z: slope*0.0722, w: 0)
            return image.applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": luma, "inputGVector": luma, "inputBVector": luma,
                "inputBiasVector": CIVector(x: bias, y: bias, z: bias, w: 0)
            ]).applyingFilter("CIColorClamp")
        }
        if grade.target == 1 { return ramp(-2, 1) }
        if grade.target == 3 { return ramp(2, -1) }
        return ramp(2, 0).applyingFilter("CIMinimumCompositing", parameters: [kCIInputBackgroundImageKey: ramp(-2, 2)])
    }

    func apply(_ input: CIImage, size: CGSize) throws -> CIImage {
        let bounds = CGRect(origin: .zero, size: size)
        let image = input.cropped(to: bounds)
        let g = grade
        let e = CGFloat(exp2(Double(g.ev) / 22))
        let t = CGFloat(g.temperature) * 0.004, m = CGFloat(g.tint) * 0.002
        let corrected = image.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: e * (1 + t + m), y: 0, z: 0, w: 0),
            "inputGVector": CIVector(x: 0, y: e * (1 - 1.5 * m), z: 0, w: 0),
            "inputBVector": CIVector(x: 0, y: 0, z: e * (1 - t + m), w: 0)
        ]).applyingFilter("CIColorClamp", parameters: [
            "inputMinComponents": CIVector(x: 0, y: 0, z: 0, w: 0),
            "inputMaxComponents": CIVector(x: 1, y: 1, z: 1, w: 1)
        ])
        var mapped = corrected
        if let lut = g.lut, let cube, g.intensity > 0 {
            mapped = corrected.applyingFilter("CIColorCube", parameters: [
                "inputCubeDimension": lut.size, "inputCubeData": cube
            ])
        }
        var result = mapped
        if g.lut != nil && g.intensity < 100 {
            result = corrected.applyingFilter("CIDissolveTransition", parameters: [
                kCIInputTargetImageKey: mapped, kCIInputTimeKey: Double(g.intensity) / 100
            ])
        }
        func restrictTo(_ mask: CIImage) {
            result = result.applyingFilter("CIBlendWithMask", parameters: [
                kCIInputBackgroundImageKey: image, kCIInputMaskImageKey: mask.cropped(to: bounds)
            ])
        }
        if g.target != 0 { restrictTo(tonalMask(image)) }
        if g.mask != 0 { restrictTo(try spatialMask(size)) }
        return result.cropped(to: bounds)
    }
}
