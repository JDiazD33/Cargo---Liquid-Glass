import CoreGraphics
import CoreVideo
import Foundation
import ImageIO
import Metal
import UniformTypeIdentifiers

enum Palette: String, CaseIterable, Codable {
    case cobalt = "Cobalto"
    case cherry = "Cereza"
    case amber = "Ámbar"
    case iris = "Iris"
    case jade = "Jade"
    case silver = "Plata"
    case ice = "Glaciar"
    case lagoon = "Laguna"
    case lime = "Lima"
    case honey = "Miel"
    case coral = "Coral"
    case rose = "Rosa"
    case aurora = "Boreal"
    case dusk = "Atardecer"
    case ultraviolet = "Ultravioleta"
    case copper = "Cobre"
    case orchid = "Orquídea"
    case oil = "Petróleo"

    var colors: [SIMD4<Float>] {
        switch self {
        case .cobalt: return [[0.035, 0.10, 0.62, 1], [0.025, 0.16, 1, 1], [0.28, 0.71, 1, 1]]
        case .cherry: return [[0.62, 0.014, 0.05, 1], [1, 0.012, 0.065, 1], [1, 0.31, 0.22, 1]]
        case .amber: return [[0.47, 0.14, 0.018, 1], [1, 0.34, 0.025, 1], [1, 0.79, 0.33, 1]]
        case .iris: return [[0.17, 0.023, 0.42, 1], [0.43, 0.046, 1, 1], [1, 0.38, 0.85, 1]]
        case .jade: return [[0.008, 0.35, 0.26, 1], [0.011, 0.91, 0.57, 1], [0.49, 1, 0.73, 1]]
        case .silver: return [[0.23, 0.27, 0.34, 1], [0.52, 0.61, 0.75, 1], [0.84, 0.92, 1, 1]]
        case .ice: return [[0.034, 0.19, 0.55, 1], [0.15, 0.74, 1, 1], [0.89, 1, 1, 1]]
        case .lagoon: return [[0.01, 0.12, 0.25, 1], [0.005, 0.56, 0.63, 1], [0.1, 1, 0.88, 1]]
        case .lime: return [[0.09, 0.32, 0.03, 1], [0.47, 0.92, 0.02, 1], [0.95, 1, 0.3, 1]]
        case .honey: return [[0.51, 0.18, 0.03, 1], [1, 0.69, 0.03, 1], [1, 0.96, 0.58, 1]]
        case .coral: return [[0.53, 0.014, 0.1, 1], [1, 0.16, 0.08, 1], [1, 0.62, 0.39, 1]]
        case .rose: return [[0.37, 0.02, 0.19, 1], [1, 0.21, 0.54, 1], [1, 0.82, 0.87, 1]]
        case .aurora: return [[0.08, 0.01, 0.34, 1], [0.05, 0.98, 0.69, 1], [0.61, 0.19, 1, 1]]
        case .dusk: return [[0.32, 0.02, 0.43, 1], [1, 0.051, 0.32, 1], [1, 0.64, 0.04, 1]]
        case .ultraviolet: return [[0.12, 0.01, 0.34, 1], [0.22, 0.035, 1, 1], [0.1, 0.85, 1, 1]]
        case .copper: return [[0.3, 0.032, 0.01, 1], [0.73, 0.2, 0.05, 1], [1, 0.69, 0.45, 1]]
        case .orchid: return [[0.25, 0.01, 0.21, 1], [0.94, 0.012, 0.89, 1], [0.39, 0.13, 1, 1]]
        case .oil: return [[0.005, 0.035, 0.16, 1], [0.013, 0.17, 0.33, 1], [0.06, 0.96, 0.68, 1]]
        }
    }
}

enum Finish: String, CaseIterable, Codable {
    case glass = "Vidrio"
    case frost = "Escarcha"
    case chrome = "Cromo"
    case neon = "Neón"
    case prism = "Prisma"
    case orbit = "Órbita"
    case facets = "Facetas"
    case aurora = "Aurora"
    case reef = "Arrecife"
    case abyss = "Abismo"
    case bubbles = "Burbujas"
    case vortex = "Remolino"
    case corona = "Corona"
    case flames = "Llamas"
    case magma = "Magma"
    case flare = "Estallido"

    enum Family: String, CaseIterable, Codable {
        case glass = "Vidrio"
        case prism = "Prisma"
        case water = "Agua"
        case sun = "Sol"

        var variants: [Finish] { Finish.allCases.filter { $0.family == self } }
    }

    var family: Family {
        switch self {
        case .glass, .frost, .chrome, .neon: return .glass
        case .prism, .orbit, .facets, .aurora: return .prism
        case .reef, .abyss, .bubbles, .vortex: return .water
        case .corona, .flames, .magma, .flare: return .sun
        }
    }
    var variant: Float {
        switch self {
        case .glass, .prism, .reef, .corona: return 0
        case .frost, .orbit, .abyss, .flames: return 1
        case .chrome, .facets, .bubbles, .magma: return 2
        case .neon, .aurora, .vortex, .flare: return 3
        }
    }
}

enum WavePattern: String, CaseIterable, Codable {
    case original = "Natural"
    case rings = "Anillos"
    case spiral = "Espiral"
    case tide = "Marea"
    case cross = "Cruce"
    case petal = "Pétalos"
    case pulse = "Pulso"

    var code: Float { Float(Self.allCases.firstIndex(of: self)!) }
}

struct Settings: Equatable, Codable {
    // The active mode supplies the clip or intro at render time.
    enum CodingKeys: CodingKey {
        case finish, palette, customLight, intensity, speed, scale, damping, pattern, density
        case bands, brightness, dispersion, rotation
    }
    var intro: Intro?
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
    var pattern = WavePattern.original
    var density: Float = 1
    var bands = SIMD4<Float>(repeating: 1)
    var brightness: Float = 1
    var dispersion: Float = 1
    var rotation: Float = 0
    // Only set for playback/export of an unedited reference.
    var reference: ReferenceVideo?
    var referenceStart = 0.0

    mutating func selectFamily(_ family: Finish.Family) {
        guard family != finish.family, let first = family.variants.first else { return }
        finish = first
        guard customLight == nil else { return }
        if family == .water { palette = .lagoon }
        if family == .sun { palette = .amber }
    }

    mutating func resetWaves() {
        let defaults = Settings()
        intensity = defaults.intensity
        speed = defaults.speed
        damping = defaults.damping
        pattern = defaults.pattern
        density = defaults.density
        bands = defaults.bands
    }
}

/// One renderer per job. Preview, PNG and movies share exactly the same passes.
final class Renderer {
    let device: MTLDevice
    private let queue: MTLCommandQueue
    private let liquid, illuminate, prism: MTLComputePipelineState
    private let water, solar, footage, presentation: MTLComputePipelineState
    private var clip: ReferenceFrames?
    private let field: MTLTexture
    private let sound: Sound
    private let samples: MTLBuffer
    private var height: MTLTexture?
    private var surface: MTLTexture?
    private let silhouette: CGImage
    private var closingIcon: CGImage?
    private var titleCard: TitleCard?
    private var cache: CVMetalTextureCache?

    init(sound: Sound, emblem: EmblemField) throws {
        self.sound = sound
        silhouette = emblem.silhouette
        guard let gpu = MTLCreateSystemDefaultDevice(), let queue = gpu.makeCommandQueue() else {
            throw CargoError.message("Cargo necesita una GPU compatible con Metal.")
        }
        device = gpu
        self.queue = queue
        let source = try String(contentsOf: resource("Surface", "metal"), encoding: .utf8)
        let library = try gpu.makeLibrary(source: source, options: nil)
        guard let compute = library.makeFunction(name: "liquid"),
            let shade = library.makeFunction(name: "illuminate"),
            let lens = library.makeFunction(name: "prism"),
            let ocean = library.makeFunction(name: "water"),
            let sun = library.makeFunction(name: "solar"),
            let video = library.makeFunction(name: "footage"),
            let intro = library.makeFunction(name: "presentation")
        else {
            throw CargoError.message("No se encontraron los programas de Metal.")
        }
        liquid = try gpu.makeComputePipelineState(function: compute)
        illuminate = try gpu.makeComputePipelineState(function: shade)
        prism = try gpu.makeComputePipelineState(function: lens)
        water = try gpu.makeComputePipelineState(function: ocean)
        solar = try gpu.makeComputePipelineState(function: sun)
        footage = try gpu.makeComputePipelineState(function: video)
        presentation = try gpu.makeComputePipelineState(function: intro)
        let n = EmblemField.size
        let desc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .r32Float, width: n, height: n, mipmapped: false)
        desc.storageMode = .shared
        guard let texture = gpu.makeTexture(descriptor: desc),
            let audio = gpu.makeBuffer(
                bytes: sound.waves, length: sound.waves.count * 16, options: .storageModeShared)
        else { throw CargoError.message("Memoria insuficiente para la escena.") }
        texture.replace(
            region: MTLRegionMake2D(0, 0, n, n), mipmapLevel: 0, withBytes: emblem.distances,
            bytesPerRow: n * 4)
        field = texture
        samples = audio
        CVMetalTextureCacheCreate(nil, nil, gpu, nil, &cache)
    }

    func render(_ frame: MTLTexture, at time: Double, _ settings: Settings, drawable: MTLDrawable? = nil)
        throws
    {
        let n = frame.width
        var passes: [(MTLComputePipelineState, MTLTexture, MTLTexture)]
        var timing = SIMD4<Float>.zero
        var decoded: CVMetalTexture?
        if let film = settings.reference {
            if clip?.film !== film { clip = ReferenceFrames(film) }
            guard let clip, let cache else { throw CargoError.message("No se pudo abrir la referencia.") }
            // Match Track.segment: loop the remaining source after the in point.
            let start = settings.referenceStart
            let relative = min(time, max(0, sound.duration - 1.0 / 48000))
            let sourceTime = start + relative.truncatingRemainder(dividingBy: film.duration - start)
            let buffer = try clip.frame(at: sourceTime)
            guard
                CVMetalTextureCacheCreateTextureFromImage(
                    nil, cache, buffer, nil, .bgra8Unorm, CVPixelBufferGetWidth(buffer),
                    CVPixelBufferGetHeight(buffer), 0, &decoded) == kCVReturnSuccess,
                let decoded, let texture = CVMetalTextureGetTexture(decoded)
            else { throw CargoError.message("No se pudo leer la imagen de referencia.") }
            passes = [(footage, texture, frame)]
        } else {
            clip = nil
            let target: MTLTexture
            if let intro = settings.intro {
                target = try intermediate(surface, size: n, format: .rgba8Unorm)
                surface = target
                if titleCard?.title != intro.title || titleCard?.icon != intro.icon {
                    let icon =
                        titleCard?.icon == intro.icon ? closingIcon : try intro.icon.image(logo: silhouette)
                    titleCard = try TitleCard(
                        device: device, title: intro.title, icon: intro.icon, image: icon)
                    closingIcon = icon
                }
                timing = intro.timing(at: time, duration: sound.duration)
                timing.w = intro.icon == .mark(.video) ? titleCard?.iconEdge ?? -1 : -1
            } else {
                target = frame
            }
            switch settings.finish.family {
            case .glass:
                let map = try intermediate(height, size: n, format: .rgba32Float)
                height = map
                passes = [(liquid, field, map), (illuminate, map, target)]
            case .prism: passes = [(prism, field, target)]
            case .water: passes = [(water, field, target)]
            case .sun: passes = [(solar, field, target)]
            }
            if settings.intro != nil {
                if timing.y >= 1 { passes.removeAll() }
                passes.append((presentation, target, frame))
            }
        }
        guard let command = queue.makeCommandBuffer() else {
            throw CargoError.message("No se pudo preparar el fotograma.")
        }
        let rate = Float(Sound.ticks)
        let energy = sound.energy(at: time, bands: settings.bands) * settings.intensity
        let flow = sound.flow(at: time, bands: settings.bands) * settings.intensity * settings.speed
        let variant =
            settings.reference.map { $0.profile == .youtube ? Float(1) : 0 } ?? settings.finish.variant
        let angle = settings.rotation * .pi / 180
        let parameters =
            [
                SIMD4<Float>(Float(time) * rate, Float(samples.length / 16 - 1), rate, settings.intensity),
                SIMD4<Float>(settings.speed, settings.scale, settings.damping, energy),
                SIMD4<Float>(
                    variant, settings.pattern.code, settings.density, settings.brightness),
                SIMD4<Float>(cos(angle), sin(angle), settings.dispersion, flow),
                settings.bands,
            ] + settings.lights + [timing]
        for (pipeline, input, output) in passes {
            guard let encoder = command.makeComputeCommandEncoder() else {
                throw CargoError.message("Falló la codificación en Metal.")
            }
            encoder.setComputePipelineState(pipeline)
            encoder.setTexture(input, index: 0)
            encoder.setTexture(output, index: 1)
            if pipeline === presentation { encoder.setTexture(titleCard?.texture, index: 2) }
            encoder.setBuffer(samples, offset: 0, index: 0)
            encoder.setBytes(parameters, length: parameters.count * 16, index: 1)
            let width = pipeline.threadExecutionWidth
            encoder.dispatchThreads(
                MTLSize(width: n, height: n, depth: 1),
                threadsPerThreadgroup: MTLSize(
                    width: width, height: min(8, pipeline.maxTotalThreadsPerThreadgroup / width), depth: 1))
            encoder.endEncoding()
        }
        if let decoded { command.addCompletedHandler { _ in withExtendedLifetime(decoded) {} } }
        if let drawable { command.present(drawable) }
        command.commit()
        if drawable == nil {
            command.waitUntilCompleted()
            if let error = command.error { throw error }
        }
    }

    func discardSurfaces() {
        height = nil
        surface = nil
        clip = nil
        closingIcon = nil
        titleCard = nil
    }

    private func intermediate(_ cached: MTLTexture?, size n: Int, format: MTLPixelFormat) throws -> MTLTexture
    {
        if let cached, cached.width == n { return cached }
        let desc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: format, width: n, height: n, mipmapped: false)
        desc.usage = [.shaderRead, .shaderWrite]
        desc.storageMode = .private
        guard let texture = device.makeTexture(descriptor: desc) else {
            throw CargoError.message("No hay memoria suficiente para la superficie.")
        }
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
        guard let dest = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)
        else {
            throw CargoError.message("No se pudo iniciar el PNG.")
        }
        CGImageDestinationAddImage(dest, image, nil)
        guard CGImageDestinationFinalize(dest) else { throw CargoError.message("No se pudo guardar el PNG.") }
        try data.write(to: url, options: .atomic)
    }
}
