import CoreGraphics
import Foundation
import ImageIO

enum Emblem: String, CaseIterable, Codable {
    case cargo = "Cargo"
    case connection = "Connection"
    case mac = "Mac Device"
    case note = "Nota"
    var url: URL {
        switch self {
        case .cargo: return resource("cargo-liquid-glass-v3-mask", "png")
        case .connection: return resource("connection-v4-mask", "png")
        case .mac: return resource("mac-device-v4-mask", "png")
        case .note: return resource("nota-mask", "png")
        }
    }
}

func resource(_ name: String, _ ext: String) -> URL {
    Bundle.main.resourceURL!.appendingPathComponent(name).appendingPathExtension(ext)
}

/// Normalize transparency and opaque backgrounds identically for both ends of an intro.
struct LogoMask {
    let coverage: [UInt8]
    let width: Int
    let bounds: CGRect

    init(url: URL) throws {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: 2048, kCGImageSourceCreateThumbnailWithTransform: true,
        ]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
            let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        else {
            throw CargoError.message("No se pudo abrir el logo. Prueba un PNG o JPG.")
        }
        try self.init(image: image)
    }

    init(image: CGImage) throws {
        let w = image.width
        let h = image.height
        var rgba = [UInt8](repeating: 0, count: w * h * 4)
        try rgba.withUnsafeMutableBytes { data in
            guard
                let context = CGContext(
                    data: data.baseAddress, width: w, height: h, bitsPerComponent: 8,
                    bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                        | CGBitmapInfo.byteOrder32Big.rawValue)
            else { throw CargoError.message("No se pudo leer la imagen.") }
            context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        }
        var coverage = stride(from: 3, to: rgba.count, by: 4).map { Int(rgba[$0]) }
        if coverage.min() == coverage.max() {
            var border = [Int]()
            for i in coverage.indices {
                let p = 4 * i
                coverage[i] = (Int(rgba[p]) * 54 + Int(rgba[p + 1]) * 183 + Int(rgba[p + 2]) * 19) / 256
                if i < w || i >= (h - 1) * w || i % w == 0 || i % w == w - 1 { border.append(coverage[i]) }
            }
            let background = border.sorted()[border.count / 2]
            coverage = coverage.map { abs($0 - background) }
        }
        guard let peak = coverage.max(), peak > 0 else {
            throw CargoError.message("El logo necesita una silueta visible.")
        }
        let threshold = (peak + 1) / 2
        var x0 = w
        var y0 = h
        var x1 = -1
        var y1 = -1
        for i in coverage.indices where coverage[i] >= threshold {
            x0 = min(x0, i % w)
            x1 = max(x1, i % w)
            y0 = min(y0, i / w)
            y1 = max(y1, i / w)
        }
        self.coverage = coverage.map { UInt8(($0 * 255 + peak / 2) / peak) }
        width = w
        bounds = CGRect(x: x0, y: y0, width: x1 - x0 + 1, height: y1 - y0 + 1)
    }

    func cropped() throws -> CGImage {
        guard let provider = CGDataProvider(data: Data(coverage) as CFData),
            let image = CGImage(
                width: width, height: coverage.count / width, bitsPerComponent: 8, bitsPerPixel: 8,
                bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: [],
                provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent
            )?.cropping(to: bounds)
        else { throw CargoError.message("No se pudo recortar el ícono.") }
        return image
    }
}

struct EmblemField {
    static let size = 1024
    let distances: [Float]
    let silhouette: CGImage

    init(url: URL) throws {
        let logo = try LogoMask(url: url)
        silhouette = try logo.cropped()
        let x0 = Int(logo.bounds.minX)
        let x1 = Int(logo.bounds.maxX) - 1
        let y0 = Int(logo.bounds.minY)
        let y1 = Int(logo.bounds.maxY) - 1
        let n = Self.size
        let scale = Double(max(x1 - x0 + 1, y1 - y0 + 1)) / (Double(n) * 0.61)
        var mask = [Bool](repeating: false, count: n * n)
        for y in 0..<n {
            let j = Int(floor(Double(y - n / 2) * scale + Double(y0 + y1 + 1) * 0.5))
            if j < y0 || j > y1 { continue }
            for x in 0..<n {
                let i = Int(floor(Double(x - n / 2) * scale + Double(x0 + x1 + 1) * 0.5))
                if i >= x0 && i <= x1 { mask[y * n + x] = logo.coverage[j * logo.width + i] >= 128 }
            }
        }
        guard mask.contains(true) else { throw CargoError.message("El logo necesita una silueta visible.") }
        let outside = Self.edt(mask, true)
        let inside = Self.edt(mask, false)
        var field = mask.indices.map {
            (sqrt(outside[$0]) - sqrt(inside[$0]) + (mask[$0] ? 0.5 : -0.5)) * (2 / Float(n))
        }
        // Smooth before differentiation so antialiased source pixels don't sparkle.
        var temp = field
        for _ in 0..<6 {
            for y in 0..<n {
                var sum: Float = 0
                for i in -4...4 { sum += field[y * n + max(0, i)] }
                for x in 0..<n {
                    temp[x * n + y] = sum / 9
                    sum += field[y * n + min(n - 1, x + 5)] - field[y * n + max(0, x - 4)]
                }
            }
            swap(&temp, &field)
        }
        distances = field
    }

    /// Squared Euclidean distance via lower envelopes of 1D parabolas.
    private static func edt(_ mask: [Bool], _ feature: Bool) -> [Float] {
        let n = size
        var a = mask.map { $0 == feature ? Float(0) : Float(4 * n * n) }
        var b = a
        var sites = [Int](repeating: 0, count: n)
        var cuts = [Float](repeating: 0, count: n + 1)
        for _ in 0..<2 {
            for y in 0..<n {
                let row = y * n
                var end = 0
                sites[0] = 0
                cuts[0] = -.infinity
                cuts[1] = .infinity
                for q in 1..<n {
                    var cross: Float
                    while true {
                        let p = sites[end]
                        cross = (a[row + q] - a[row + p] + Float(q * q - p * p)) / Float(2 * (q - p))
                        if cross > cuts[end] { break }
                        end -= 1
                    }
                    end += 1
                    sites[end] = q
                    cuts[end] = cross
                    cuts[end + 1] = .infinity
                }
                var active = 0
                for x in 0..<n {
                    while cuts[active + 1] < Float(x) { active += 1 }
                    let p = sites[active]
                    b[x * n + y] = a[row + p] + Float((x - p) * (x - p))
                }
            }
            swap(&a, &b)
        }
        return a
    }
}
