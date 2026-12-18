import AppKit
import CoreText
import Metal

enum SceneMode: String, CaseIterable, Codable {
    case original = "Original"
    case logo = "Logo"
    case intro = "Intro"
}

struct Intro: Equatable, Codable {
    enum Transition: String, CaseIterable, Codable {
        case ripple = "Ondas"
        case sweep = "Barrido"
        case flare = "Destello"
    }

    enum Icon: Equatable, Codable {
        case logo
        case apple
        case mark(Mark)
        case emblem(Emblem)
        case image(URL)
        case none

        var title: String {
            switch self {
            case .logo: return "Mismo logo"
            case .apple: return " Apple"
            case .mark(let mark): return mark.rawValue
            case .emblem(let emblem): return emblem.rawValue
            case .image(let url): return url.deletingPathExtension().lastPathComponent
            case .none: return "Solo nombre"
            }
        }

        func image(logo: CGImage) throws -> CGImage? {
            switch self {
            case .logo: return logo
            case .image(let url): return try LogoMask(url: url).cropped()
            case .emblem(let emblem): return try LogoMask(url: emblem.url).cropped()
            case .none: return nil
            case .apple, .mark:
                let design: LogoDesign
                if case .mark(let mark) = self {
                    design = LogoDesign(mark: mark)
                } else {
                    design = LogoDesign(mode: .text, text: "", face: .bold)
                }
                guard let image = design.mask(size: 768) else {
                    throw CargoError.message("No se pudo dibujar el ícono de cierre.")
                }
                return try LogoMask(image: image).cropped()
            }
        }
    }

    var name: String
    var icon: Icon = .logo
    var transition: Transition = .ripple
    var changeAt = 0.5
    var title: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    var valid: Bool { !title.isEmpty || icon != .none }

    func transitionRange(duration: Double) -> ClosedRange<Double> {
        let start = changeAt * duration
        return start...(start + min(1.35, (duration - start) * 0.65))
    }

    // Progress depends only on the time in the active clip, including when it loops.
    func timing(at time: Double, duration: Double) -> SIMD4<Float> {
        let range = transitionRange(duration: duration)
        let entrance = min(0.72, range.lowerBound * 0.55)
        func progress(_ t: Double, _ span: Double) -> Float {
            Float(max(0, min(1, t / max(0.000001, span))))
        }
        return [
            progress(time, entrance), progress(time - range.lowerBound, range.upperBound - range.lowerBound),
            Float(Transition.allCases.firstIndex(of: transition)!), 0,
        ]
    }
}

extension Profile {
    var intro: Intro {
        switch self {
        case .apple: return Intro(name: "Music", icon: .apple, changeAt: 0.30)
        case .youtube: return Intro(name: "YouTube", icon: .mark(.video), transition: .sweep, changeAt: 0.32)
        case .dive: return Intro(name: rawValue, changeAt: 0.60)
        case .blaze: return Intro(name: rawValue, transition: .flare, changeAt: 0.55)
        case .cargo: return Intro(name: rawValue)
        }
    }
}

/// A high-resolution single-channel strip. Rebuild only when the lettering or icon changes.
struct TitleCard {
    let title: String
    let icon: Intro.Icon
    let texture: MTLTexture
    let iconEdge: Float

    init(device: MTLDevice, title: String, icon: Intro.Icon, image: CGImage?) throws {
        self.title = title
        self.icon = icon
        let width = 2048
        let height = 640
        let desc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .r8Unorm, width: width, height: height, mipmapped: false)
        desc.storageMode = .shared
        guard let texture = device.makeTexture(descriptor: desc),
            let context = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue),
            let bytes = context.data
        else { throw CargoError.message("No se pudo preparar el cierre de la intro.") }

        let font = NSFont.systemFont(ofSize: 360, weight: .bold)
        let line = CTLineCreateWithAttributedString(
            NSAttributedString(string: title, attributes: [.font: font, .foregroundColor: NSColor.white]))
        let bounds = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
        let text = bounds.isEmpty ? CGRect.zero : bounds
        let cap = font.capHeight
        let ratio = image.map { CGFloat($0.width) / CGFloat($0.height) } ?? 1
        let h = image == nil ? 0 : cap * min(1.14, 1.68 / ratio)
        let w = h * ratio
        let gap = w == 0 || text.isEmpty ? 0 : cap * (icon == .apple ? 0.16 : 0.26)
        let total = w + gap + text.width
        let scale = min(0.78 * CGFloat(width) / max(1, total), 0.14 * CGFloat(width) / max(cap, text.height))
        context.translateBy(x: CGFloat(width) / 2, y: CGFloat(height) / 2)
        context.scaleBy(x: scale, y: scale)
        if let image {
            context.interpolationQuality = .high
            context.draw(image, in: CGRect(x: -total / 2, y: -h / 2, width: w, height: h))
        }
        context.textPosition = CGPoint(x: -total / 2 + w + gap - text.minX, y: -text.midY)
        CTLineDraw(line, context)
        iconEdge = Float((-total / 2 + w + gap / 2) * scale / CGFloat(width))
        texture.replace(
            region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0, withBytes: bytes, bytesPerRow: width
        )
        self.texture = texture
    }
}
