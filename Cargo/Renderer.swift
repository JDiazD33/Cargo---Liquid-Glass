import CoreGraphics
import CoreVideo
import Foundation
import ImageIO
import Metal
import UniformTypeIdentifiers

enum Palette: String, CaseIterable {
    case cobalt = "Cobalto"
    case cherry = "Cereza"
    case amber = "Ámbar"
    case iris = "Iris"
    case jade = "Jade"
    case silver = "Plata"

    var colors: [SIMD4<Float>] {
        switch self {
        case .cobalt: return [[0.035, 0.10, 0.62, 1], [0.025, 0.16, 1, 1], [0.28, 0.71, 1, 1]]
        case .cherry: return [[0.62, 0.014, 0.05, 1], [1, 0.012, 0.065, 1], [1, 0.31, 0.22, 1]]
        case .amber: return [[0.47, 0.14, 0.018, 1], [1, 0.34, 0.025, 1], [1, 0.79, 0.33, 1]]
        case .iris: return [[0.17, 0.023, 0.42, 1], [0.43, 0.046, 1, 1], [1, 0.38, 0.85, 1]]
        case .jade: return [[0.008, 0.35, 0.26, 1], [0.011, 0.91, 0.57, 1], [0.49, 1, 0.73, 1]]
        case .silver: return [[0.23, 0.27, 0.34, 1], [0.52, 0.61, 0.75, 1], [0.84, 0.92, 1, 1]]
        }
    }
}

enum Finish: String, CaseIterable {
    case glass = "Vidrio"
    case prism = "Prisma"
}

struct Settings: Equatable {
    var finish = Finish.glass
    var palette = Palette.cobalt
    var customLight: SIMD4<Float>?
    var lightName: String { customLight == nil ? palette.rawValue : "Personalizado" }
    var lights: [SIMD4<Float>] {
        guard let tint = customLight else { return palette.colors }
        return [0.48 * tint, tint, 0.63 * tint + SIMD4<Float>(repeating: 0.32)]
    }
    var intensity: Float = 1
    var speed: Float = 1.32
    var scale: Float = 1
    var damping: Float = 1.7
}

/// One renderer per job. Preview, PNG and movies share exactly the same passes.
final class Renderer {
    let device: MTLDevice
    private let queue: MTLCommandQueue
    private let liquid, illuminate, prism: MTLComputePipelineState
    private let field: MTLTexture
    private let sound: Sound
    private let samples: MTLBuffer
    private var height: MTLTexture?
    private var cache: CVMetalTextureCache?

    init(sound: Sound, emblem: EmblemField) throws {
        self.sound = sound
        guard let gpu = MTLCreateSystemDefaultDevice(), let queue = gpu.makeCommandQueue() else {
            throw CargoError.message("Cargo necesita una GPU compatible con Metal.")
        }
        device = gpu
        self.queue = queue
        let source = try String(contentsOf: resource("Surface", "metal"), encoding: .utf8)
        let library = try gpu.makeLibrary(source: source, options: nil)
        guard let compute = library.makeFunction(name: "liquid"),
            let shade = library.makeFunction(name: "illuminate"),
            let lens = library.makeFunction(name: "prism")
        else {
            throw CargoError.message("No se encontraron los programas de Metal.")
        }
        liquid = try gpu.makeComputePipelineState(function: compute)
        illuminate = try gpu.makeComputePipelineState(function: shade)
        prism = try gpu.makeComputePipelineState(function: lens)
        let n = EmblemField.size
        let desc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .r32Float, width: n, height: n, mipmapped: false)
        desc.storageMode = .shared
        guard let texture = gpu.makeTexture(descriptor: desc),
            let audio = gpu.makeBuffer(
                bytes: sound.waves, length: sound.waves.count * 16, options: .storageModeShared)
        else { throw CargoError.message("Memoria insuficiente para la escena.") }
        texture.replace(
            region: MTLRegionMake2D(0, 0, n, n), mipmapLevel: 0, withBytes: emblem.distances, bytesPerRow: n * 4)
        field = texture
        samples = audio
        CVMetalTextureCacheCreate(nil, nil, gpu, nil, &cache)
    }

    func render(_ frame: MTLTexture, at time: Double, _ settings: Settings, drawable: MTLDrawable? = nil) throws {
        let n = frame.width
        let passes: [(MTLComputePipelineState, MTLTexture, MTLTexture)]
        if settings.finish == .prism {
            passes = [(prism, field, frame)]
        } else {
            let height = try heightMap(size: n)
            passes = [(liquid, field, height), (illuminate, height, frame)]
        }
        guard let command = queue.makeCommandBuffer() else {
            throw CargoError.message("No se pudo preparar el fotograma.")
        }
        let rate = Float(Sound.ticks)
        let energy = sound.energy(at: time) * settings.intensity
        let parameters =
            [
                SIMD4<Float>(Float(time) * rate, Float(samples.length / 16 - 1), rate, settings.intensity),
                SIMD4<Float>(settings.speed, settings.scale, settings.damping, energy),
            ] + settings.lights
        for (pipeline, input, output) in passes {
            guard let encoder = command.makeComputeCommandEncoder() else {
                throw CargoError.message("Falló la codificación en Metal.")
            }
            encoder.setComputePipelineState(pipeline)
            encoder.setTexture(input, index: 0)
            encoder.setTexture(output, index: 1)
            encoder.setBuffer(samples, offset: 0, index: 0)
            encoder.setBytes(parameters, length: parameters.count * 16, index: 1)
            let width = pipeline.threadExecutionWidth
            encoder.dispatchThreads(
                MTLSize(width: n, height: n, depth: 1),
                threadsPerThreadgroup: MTLSize(
                    width: width, height: min(8, pipeline.maxTotalThreadsPerThreadgroup / width), depth: 1))
            encoder.endEncoding()
        }
        if let drawable { command.present(drawable) }
        command.commit()
        if drawable == nil {
            command.waitUntilCompleted()
            if let error = command.error { throw error }
        }
    }

    private func heightMap(size n: Int) throws -> MTLTexture {
        if let height, height.width == n { return height }
        let desc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rgba32Float, width: n, height: n, mipmapped: false)
        desc.usage = [.shaderRead, .shaderWrite]
        desc.storageMode = .private
        guard let texture = device.makeTexture(descriptor: desc) else {
            throw CargoError.message("No hay memoria suficiente para la superficie.")
        }
        height = texture
        return texture
    }

    func render(_ buffer: CVPixelBuffer, at time: Double, _ settings: Settings) throws {
        let n = CVPixelBufferGetWidth(buffer)
        var image: CVMetalTexture?
        guard let cache,
            CVMetalTextureCacheCreateTextureFromImage(nil, cache, buffer, nil, .bgra8Unorm, n, n, 0, &image)
                == kCVReturnSuccess,
            let image, let texture = CVMetalTextureGetTexture(image)
        else {
            throw CargoError.message("No se pudo compartir el fotograma con el codificador.")
        }
        try withExtendedLifetime(image) { try render(texture, at: time, settings) }
    }

    func snapshot(at time: Double, size n: Int, settings: Settings) throws -> CGImage {
        let desc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rgba8Unorm, width: n, height: n, mipmapped: false)
        desc.usage = .shaderWrite
        desc.storageMode = .shared
        guard let texture = device.makeTexture(descriptor: desc) else {
            throw CargoError.message("No hay memoria suficiente para la imagen.")
        }
        try render(texture, at: time, settings)
        var pixels = Data(count: n * n * 4)
        pixels.withUnsafeMutableBytes { bytes in
            texture.getBytes(
                bytes.baseAddress!, bytesPerRow: n * 4, from: MTLRegionMake2D(0, 0, n, n), mipmapLevel: 0)
        }
        guard let provider = CGDataProvider(data: pixels as CFData),
            let image = CGImage(
                width: n, height: n, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: n * 4,
                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue),
                provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        else {
            throw CargoError.message("No se pudo crear la imagen.")
        }
        return image
    }

    func png(to url: URL, at time: Double, size: Int, settings: Settings) throws {
        let image = try snapshot(at: time, size: size, settings: settings)
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else {
            throw CargoError.message("No se pudo iniciar el PNG.")
        }
        CGImageDestinationAddImage(dest, image, nil)
        guard CGImageDestinationFinalize(dest) else { throw CargoError.message("No se pudo guardar el PNG.") }
        try data.write(to: url, options: .atomic)
    }
}
