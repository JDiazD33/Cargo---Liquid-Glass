import AppKit
import CoreText
import ImageIO
import UniformTypeIdentifiers

enum Mark: String, CaseIterable, Codable {
    case heart = "Corazón"
    case shine = "Destello"
    case wave = "Señal"
    case orbit = "Planeta"
    case pinwheel = "Molinete"
    case star = "Estrella"
    case bolt = "Rayo"
    case drop = "Gota"
    case moon = "Luna"
    case sun = "Sol"
    case flower = "Flor"
    case bloom = "Trébol"
    case gear = "Engranaje"
    case infinite = "Infinito"
    case grid = "Mosaico"
    case disc = "Disco"
    case play = "Play"
    case peaks = "Cumbres"
    case diamond = "Diamante"
    case bars = "Ritmo"
    case video = "Video"
}

struct Stroke: Codable {
    var points: [CGPoint]
    let width: CGFloat
}

struct LogoDesign: Codable {
    enum Mode: String, CaseIterable, Codable {
        case library = "Íconos"
        case shape = "Generar"
        case text = "Texto"
        case sketch = "Dibujar"
    }
    enum Lettering: String, CaseIterable, Codable {
        case round = "Redonda"
        case serif = "Serif"
        case bold = "Gruesa"
        case mono = "Mono"
    }
    var mode = Mode.library
    var mark = Mark.heart
    var lobes = 7
    var depth: CGFloat = 0.37
    var twist: CGFloat = 0.22
    var hole: CGFloat = 0.17
    var text = "C"
    var face = Lettering.round
    var strokes = [Stroke]()
    var title: String {
        switch mode {
        case .library: return mark.rawValue
        case .shape: return "Forma · \(lobes)"
        case .text: return text.trimmingCharacters(in: .whitespacesAndNewlines)
        case .sketch: return "Dibujo"
        }
    }
    var valid: Bool { !title.isEmpty && (mode != .sketch || !strokes.isEmpty) }

    mutating func randomize() {
        lobes = .random(in: 3...15)
        depth = .random(in: 0.15...0.66)
        twist = .random(in: -0.47...0.47)
        hole = .random(in: 0...min(0.45, 0.85 - depth))
    }

    func mask(size: Int) -> CGImage? {
        guard valid,
            let ctx = CGContext(
                data: nil, width: size, height: size, bitsPerComponent: 8,
                bytesPerRow: size * 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        ctx.translateBy(x: 0, y: CGFloat(size))
        ctx.scaleBy(x: CGFloat(size) / 1000, y: -CGFloat(size) / 1000)
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        ctx.setStrokeColor(CGColor(gray: 1, alpha: 1))
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        switch mode {
        case .library: icon(ctx)
        case .shape: rosette(ctx, count: lobes, depth: depth, twist: twist, hole: hole)
        case .text: letters(ctx)
        case .sketch:
            for stroke in strokes {
                guard let start = stroke.points.first else { continue }
                ctx.fillEllipse(in: circle(start, stroke.width / 2))
                ctx.setLineWidth(stroke.width)
                ctx.move(to: start)
                for point in stroke.points { ctx.addLine(to: point) }
                ctx.strokePath()
            }
        }
        return ctx.makeImage()
    }

    func makeLogo() throws -> ScratchFile {
        let file = ScratchFile("png")
        guard let image = mask(size: 1536),
            let output = CGImageDestinationCreateWithURL(
                file.url as CFURL, UTType.png.identifier as CFString, 1, nil)
        else { throw CargoError.message("Completa el logo antes de usarlo.") }
        CGImageDestinationAddImage(output, image, nil)
        guard CGImageDestinationFinalize(output) else { throw CargoError.message("No se pudo crear el logo.") }
        return file
    }

    private func letters(_ ctx: CGContext) {
        let design: NSFontDescriptor.SystemDesign
        switch face {
        case .round: design = .rounded
        case .serif: design = .serif
        case .bold: design = .default
        case .mono: design = .monospaced
        }
        let base = NSFont.systemFont(ofSize: 500, weight: .black)
        let font = base.fontDescriptor.withDesign(design).flatMap { NSFont(descriptor: $0, size: 500) } ?? base
        let line = CTLineCreateWithAttributedString(
            NSAttributedString(
                string: title,
                attributes: [
                    .font: font, .foregroundColor: NSColor.white,
                ]))
        let box = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
        guard box.width > 0, box.height > 0 else { return }
        let scale = 875 / max(box.width, box.height)
        ctx.translateBy(x: 500, y: 500)
        ctx.scaleBy(x: scale, y: -scale)
        ctx.textPosition = CGPoint(x: -box.midX, y: -box.midY)
        CTLineDraw(line, ctx)
    }

    private func polar(_ a: CGFloat, _ r: CGFloat) -> CGPoint { CGPoint(x: 500 + r * sin(a), y: 500 - r * cos(a)) }
    private func circle(_ center: CGPoint, _ r: CGFloat) -> CGRect {
        CGRect(x: center.x - r, y: center.y - r, width: 2 * r, height: 2 * r)
    }
    private func rosette(_ ctx: CGContext, count: Int, depth: CGFloat, twist: CGFloat, hole: CGFloat) {
        for i in 0...1024 {
            let a = CGFloat(i) * 2 * CGFloat.pi / 1024
            let k = (1 - cos(CGFloat(count) * a)) * 0.5
            let point = polar(a + twist * k, 435 * (1 - depth * k))
            if i == 0 { ctx.move(to: point) } else { ctx.addLine(to: point) }
        }
        ctx.closePath()
        ctx.fillPath()
        if hole > 0 {
            ctx.setBlendMode(.clear)
            ctx.fillEllipse(in: circle(CGPoint(x: 500, y: 500), 435 * hole))
        }
    }
    private func icon(_ ctx: CGContext) {
        let c = CGPoint(x: 500, y: 500)
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
        func outline(_ points: [CGPoint], _ width: CGFloat) {
            ctx.setLineWidth(width)
            ctx.addLines(between: points)
            ctx.strokePath()
        }
        func solid(_ points: [CGPoint], _ rounding: CGFloat) {
            ctx.setLineWidth(rounding)
            ctx.addLines(between: points)
            ctx.closePath()
            ctx.drawPath(using: .fillStroke)
        }
        switch mark {
        case .heart:
            ctx.move(to: p(500, 890))
            ctx.addCurve(to: p(500, 220), control1: p(-310, 370), control2: p(235, -85))
            ctx.addCurve(to: p(500, 890), control1: p(765, -85), control2: p(1310, 370))
            ctx.fillPath()
        case .shine:
            ctx.move(to: p(500, 45))
            for i in 0..<4 {
                let a = CGFloat(i) * CGFloat.pi / 2
                ctx.addCurve(
                    to: polar(a + .pi / 2, 455), control1: polar(a, 115), control2: polar(a + .pi / 2, 115))
            }
            ctx.fillPath()
        case .wave, .bars:
            let heights: [CGFloat] =
                mark == .wave ? [110, 260, 115, 380, 215, 295, 94] : [150, 300, 195, 385, 270]
            let step = 850 / CGFloat(heights.count)
            for (i, h) in heights.enumerated() {
                let x = 75 + (CGFloat(i) + 0.5) * step
                outline([p(x, 500 - h), p(x, 500 + h)], step * 0.68)
            }
        case .orbit:
            ctx.translateBy(x: 500, y: 500)
            ctx.rotate(by: -0.46)
            ctx.fillEllipse(in: circle(.zero, 307))
            ctx.setLineWidth(60)
            ctx.strokeEllipse(in: CGRect(x: -470, y: -134, width: 940, height: 268))
            ctx.setBlendMode(.clear)
            ctx.setLineWidth(32)
            ctx.strokeEllipse(in: CGRect(x: -420, y: -82, width: 840, height: 164))
        case .pinwheel: rosette(ctx, count: 6, depth: 0.62, twist: 0.55, hole: 0.16)
        case .star:
            solid((0..<10).map { polar(CGFloat($0) * CGFloat.pi / 5, $0.isMultiple(of: 2) ? 409 : 215) }, 60)
        case .bolt: solid([p(600, 80), p(205, 555), p(465, 555), p(396, 920), p(800, 416), p(544, 416)], 58)
        case .drop:
            ctx.move(to: p(500, 60))
            ctx.addCurve(to: p(500, 940), control1: p(420, 220), control2: p(-195, 875))
            ctx.addCurve(to: p(500, 60), control1: p(1195, 875), control2: p(580, 220))
            ctx.fillPath()
        case .moon:
            ctx.fillEllipse(in: circle(c, 416))
            ctx.setBlendMode(.clear)
            ctx.fillEllipse(in: circle(p(676, 332), 365))
        case .sun:
            ctx.fillEllipse(in: circle(c, 228))
            for i in 0..<10 {
                let a = CGFloat(i) * CGFloat.pi / 5
                outline([polar(a, 326), polar(a, 420)], 78)
            }
        case .flower: rosette(ctx, count: 8, depth: 0.38, twist: 0, hole: 0.28)
        case .bloom: rosette(ctx, count: 4, depth: 0.54, twist: 0, hole: 0)
        case .gear:
            solid((0..<32).map { polar((CGFloat($0) - 0.5) * CGFloat.pi / 16, $0 % 4 < 2 ? 410 : 316) }, 49)
            ctx.setBlendMode(.clear)
            ctx.fillEllipse(in: circle(c, 153))
        case .infinite:
            ctx.move(to: c)
            ctx.addCurve(to: c, control1: p(20, -224), control2: p(20, 1224))
            ctx.addCurve(to: c, control1: p(980, -224), control2: p(980, 1224))
            ctx.setLineWidth(137)
            ctx.strokePath()
        case .grid:
            for x in [100, 550] {
                for y in [100, 550] {
                    ctx.addPath(
                        CGPath(
                            roundedRect: CGRect(x: x, y: y, width: 350, height: 350), cornerWidth: 94,
                            cornerHeight: 94, transform: nil))
                }
            }
            ctx.fillPath()
        case .disc:
            for r: CGFloat in [416, 242, 146, 59] { ctx.addEllipse(in: circle(c, r)) }
            ctx.fillPath(using: .evenOdd)
        case .play: solid([p(255, 167), p(825, 500), p(255, 833)], 135)
        case .video:
            ctx.move(to: p(500, 181))
            ctx.addCurve(to: p(919, 273), control1: p(851, 181), control2: p(891, 192))
            ctx.addCurve(to: p(919, 727), control1: p(956, 373), control2: p(956, 627))
            ctx.addCurve(to: p(500, 819), control1: p(891, 808), control2: p(851, 819))
            ctx.addCurve(to: p(81, 727), control1: p(149, 819), control2: p(109, 808))
            ctx.addCurve(to: p(81, 273), control1: p(44, 627), control2: p(44, 373))
            ctx.addCurve(to: p(500, 181), control1: p(109, 192), control2: p(149, 181))
            ctx.fillPath()
            ctx.setBlendMode(.clear)
            solid([p(412, 365), p(645, 500), p(412, 635)], 5)
        case .peaks: outline([p(98, 730), p(376, 235), p(677, 730), p(904, 730), p(691, 365), p(475, 730)], 106)
        case .diamond:
            outline([p(500, 104), p(875, 500), p(500, 896), p(125, 500), p(500, 104)], 110)
            solid([p(500, 342), p(644, 500), p(500, 658), p(356, 500)], 27)
        }
    }
}
