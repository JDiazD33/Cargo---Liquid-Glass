import MetalKit
import SwiftUI

struct Preview: NSViewRepresentable {
    let gpu: Renderer
    let time: Double
    let settings: Settings

    final class Canvas: MTKView {
        var gpu: Renderer?
        var frameTime = 0.0
        var settings = Settings()
        var onError: ((String) -> Void)?
        override func draw(_ dirtyRect: NSRect) {
            guard let gpu, let drawable = currentDrawable, drawable.texture.width == drawable.texture.height
            else {
                return
            }
            do { try gpu.render(drawable.texture, at: frameTime, settings, drawable: drawable) } catch {
                onError?(error.localizedDescription)
            }
        }

        override func layout() {
            super.layout()
            let side = min(1280, max(2, Int(convertToBacking(bounds).width)))
            drawableSize = CGSize(width: side, height: side)
            needsDisplay = true
        }
    }

    var onError: (String) -> Void

    func makeNSView(context: Context) -> Canvas {
        let view = Canvas(frame: .zero, device: gpu.device)
        view.framebufferOnly = false
        view.autoResizeDrawable = false
        view.colorPixelFormat = .bgra8Unorm
        view.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        view.isPaused = true
        view.enableSetNeedsDisplay = true
        view.onError = { message in DispatchQueue.main.async { onError(message) } }
        return view
    }

    func updateNSView(_ view: Canvas, context: Context) {
        view.gpu = gpu
        view.frameTime = time
        view.settings = settings
        view.needsDisplay = true
    }
}

struct Waveform: View {
    let peaks: [Float]
    let fraction: Double
    let transition: ClosedRange<Double>?
    let seek: (Double) -> Void

    private func resample(_ width: CGFloat) -> [Float] {
        guard !peaks.isEmpty else { return [] }
        let count = max(1, Int(width / 3.5))
        let peak = max(0.01, peaks.max() ?? 0)
        return (0..<count).map { i in
            let start = i * peaks.count / count
            let end = max(start + 1, (i + 1) * peaks.count / count)
            return sqrt((peaks[start..<end].max() ?? 0) / peak)
        }
    }

    var body: some View {
        GeometryReader { box in
            Canvas { ctx, size in
                let bars = resample(size.width)
                let head = size.width * fraction
                let mid = size.height / 2
                if let transition {
                    let x = size.width * transition.lowerBound
                    let width = size.width * (transition.upperBound - transition.lowerBound)
                    let region = CGRect(x: x, y: 0, width: max(2, width), height: size.height)
                    ctx.fill(Path(roundedRect: region, cornerRadius: 4), with: .color(accent.opacity(0.17)))
                    ctx.fill(Path(CGRect(x: x, y: 0, width: 1.5, height: size.height)), with: .color(accent))
                }
                for (i, level) in bars.enumerated() {
                    let x = CGFloat(i) * size.width / CGFloat(bars.count)
                    let half = max(1.5, CGFloat(level) * (mid - 3))
                    let bar = Path(
                        roundedRect: CGRect(x: x, y: mid - half, width: 2, height: 2 * half), cornerRadius: 1)
                    ctx.fill(bar, with: .color(x <= head ? .accentColor : .white.opacity(0.32)))
                }
                let cursor = CGRect(x: head - 1, y: 0, width: 2, height: size.height)
                ctx.fill(Path(roundedRect: cursor, cornerRadius: 1), with: .color(.white))
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0).onChanged { event in
                    seek(max(0, min(1, event.location.x / max(1, box.size.width))))
                })
        }
        .accessibilityLabel("Posición en la pista")
        .accessibilityValue("\(Int(fraction*100)) %")
        .accessibilityAdjustableAction { step in seek(fraction + (step == .increment ? 0.025 : -0.025)) }
    }
}
