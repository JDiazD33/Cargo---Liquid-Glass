import AVFoundation

/// A complete, reproducible scene for both the editor and the command line.
enum Profile: String, CaseIterable {
    case apple = "Apple Music"
    case youtube = "YouTube"
    case dive = "Inmersión"
    case blaze = "Llamarada"
    case cargo = "Cargo"

    var filename: String {
        switch self {
        case .apple: return "AppleMusic"
        case .youtube: return "YouTube"
        case .dive: return "Agua"
        case .blaze: return "Sol"
        case .cargo: return "Cargo"
        }
    }

    var video: URL? {
        guard self == .apple || self == .youtube else { return nil }
        return Bundle.main.url(forResource: filename, withExtension: "mp4", subdirectory: "Galeria")
    }

    var cover: URL? {
        Bundle.main.url(forResource: filename, withExtension: "png", subdirectory: "Galeria")
    }

    var subtitle: String {
        switch self {
        case .apple: return video == nil ? "Nota · Prisma" : "Made by Sound"
        case .youtube: return video == nil ? "Video · Neón" : "Buckle Up"
        case .dive: return "Agua · Arrecife"
        case .blaze: return "Sol · Llamas"
        case .cargo: return "Vidrio · Cobalto"
        }
    }

    var settings: Settings {
        switch self {
        case .apple:
            return Settings(
                finish: .prism, palette: .cobalt, intensity: 0.69, speed: 1.42,
                scale: 0.93, damping: 1.85, density: 1.09, bands: [1.12, 0.92, 0.83, 0.72],
                brightness: 1.06, dispersion: 1.28)
        case .youtube:
            return Settings(
                finish: .neon, palette: .cherry, intensity: 0.78, speed: 1.76,
                scale: 0.9, damping: 2.1, pattern: .pulse, density: 1.25,
                bands: [1.25, 0.91, 0.71, 1.02], brightness: 1.08, dispersion: 0.6)
        case .dive:
            return Settings(
                finish: .reef, palette: .lagoon, intensity: 0.85, speed: 1.03,
                scale: 0.92, damping: 1.32, pattern: .tide, density: 0.82,
                bands: [1.24, 1, 0.85, 0.67], dispersion: 1.18)
        case .blaze:
            return Settings(
                finish: .flames, palette: .amber, intensity: 1.05, speed: 1.38,
                scale: 0.84, damping: 1.49, pattern: .rings, density: 1.17,
                bands: [1.19, 0.82, 1, 1.12], dispersion: 1.28)
        case .cargo: return Settings()
        }
    }

    var emblem: Emblem { self == .apple ? .note : .cargo }

    var design: LogoDesign? {
        switch self {
        case .apple, .cargo: return nil
        case .youtube: return LogoDesign(mark: .video)
        case .dive: return LogoDesign(mark: .drop)
        case .blaze: return LogoDesign(mark: .sun)
        }
    }

    // The editable scene also works in builds that omit local reference media.
    var score: Composition {
        switch self {
        case .apple:
            return Composition(style: .crystal, seconds: 4, bpm: 124, seed: 374, density: 0.73, drums: false)
        case .youtube: return Composition(style: .pulse, seconds: 4, bpm: 110, seed: 119, density: 0.46)
        case .dive:
            return Composition(style: .haze, seconds: 8, bpm: 84, seed: 236, density: 0.82, drums: false)
        case .blaze: return Composition(style: .pulse, seconds: 6, bpm: 132, seed: 912, density: 0.87)
        case .cargo: return Composition(seconds: 6, seed: 33)
        }
    }

    var audio: URL? { self == .cargo ? resource("Resonancia", "wav") : video }

    func makeTrack() async throws -> Track {
        if let video {
            let film = try await ReferenceVideo(profile: self, url: video)
            return try await film.soundtrack()
        }
        if let audio { return try Track(url: audio) }
        return try score.makeTrack()
    }

    func poster(for sound: Sound) -> Double {
        let time: Double
        switch self {
        case .apple: time = 0.47
        case .youtube: time = 1.62
        case .dive: time = 1.18
        case .blaze: time = 0.98
        case .cargo: time = sound.posterTime
        }
        return min(time, sound.duration)
    }
}

/// Keep the video metadata off the drawing thread. Decode AAC once, respecting
/// media timestamps and encoder priming, so playback, FFT and export agree.
final class ReferenceVideo: Equatable {
    static func == (lhs: ReferenceVideo, rhs: ReferenceVideo) -> Bool { lhs === rhs }
    let profile: Profile
    let asset: AVURLAsset
    let track: AVAssetTrack
    let interval: Double
    let duration: Double

    init(profile: Profile, url: URL) async throws {
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else {
            throw CargoError.message("La referencia no contiene video.")
        }
        self.asset = asset
        self.profile = profile
        self.track = track
        let (rate, range) = try await track.load(.nominalFrameRate, .timeRange)
        interval = 1 / max(1, Double(rate))
        duration = range.duration.seconds
    }

    func soundtrack() async throws -> Track {
        guard let audio = try await asset.loadTracks(withMediaType: .audio).first else {
            throw CargoError.message("La referencia no contiene audio.")
        }
        let wav = ScratchFile("wav")
        try decode(audio, to: wav.url)
        return try Track(url: wav.url, name: profile.subtitle, temporary: wav, film: self)
    }

    private func decode(_ audio: AVAssetTrack, to url: URL) throws {
        let rate = 48000.0
        guard duration.isFinite, duration > 0, duration <= 180,
            let format = AVAudioFormat(
                commonFormat: .pcmFormatInt16, sampleRate: rate,
                channels: 2, interleaved: true),
            let pcm = AVAudioPCMBuffer(
                pcmFormat: format, frameCapacity: AVAudioFrameCount((duration * rate).rounded())),
            let data = pcm.int16ChannelData?[0]
        else { throw CargoError.message("Duración o formato de referencia no válido.") }
        let reader = try AVAssetReader(asset: asset)
        let source = AVAssetReaderTrackOutput(track: audio, outputSettings: format.settings)
        guard reader.canAdd(source) else { throw CargoError.message("No se pudo decodificar la pista.") }
        reader.add(source)
        guard reader.startReading() else {
            throw reader.error ?? CargoError.message("No se pudo leer la pista.")
        }
        pcm.frameLength = pcm.frameCapacity
        let frames = Int(pcm.frameLength)
        data.update(repeating: 0, count: frames * 2)
        var copied = 0
        while let sample = source.copyNextSampleBuffer() {
            try Task.checkCancellation()
            let start = Int((sample.presentationTimeStamp.seconds * rate).rounded())
            let first = max(0, start)
            let count = min(frames, start + sample.numSamples) - first
            guard count > 0 else { continue }
            guard let block = sample.dataBuffer,
                CMBlockBufferCopyDataBytes(
                    block, atOffset: 4 * (first - start), dataLength: count * 4,
                    destination: data.advanced(by: 2 * first)) == noErr
            else { throw CargoError.message("No se pudo copiar el audio.") }
            copied += count
        }
        if let error = reader.error { throw error }
        guard copied > 0 else { throw CargoError.message("La pista de referencia está vacía.") }
        let output = try AVAudioFile(
            forWriting: url, settings: format.settings,
            commonFormat: .pcmFormatInt16, interleaved: true)
        try output.write(from: pcm)
    }
}

/// Sequential decoding for playback/export. Hold one frame across display
/// refreshes and seek to the preceding frame when the user scrubs backwards.
final class ReferenceFrames {
    let film: ReferenceVideo
    private var interval: Double { film.interval }
    private var reader: AVAssetReader?
    private var output: AVAssetReaderTrackOutput?
    private var current: CVPixelBuffer?
    private var position = -1.0

    init(_ film: ReferenceVideo) { self.film = film }

    private func seek(to time: Double) throws {
        reader?.cancelReading()
        let reader = try AVAssetReader(asset: film.asset)
        let output = AVAssetReaderTrackOutput(
            track: film.track,
            outputSettings: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferMetalCompatibilityKey as String: true,
                kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any],
            ])
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { throw CargoError.message("No se pudo decodificar la referencia.") }
        reader.add(output)
        let start = CMTime(seconds: max(0, time - 1.5 * interval), preferredTimescale: 60000)
        reader.timeRange = CMTimeRange(start: start, duration: .positiveInfinity)
        guard reader.startReading() else {
            throw reader.error ?? CargoError.message("No se pudo iniciar la lectura del video.")
        }
        self.reader = reader
        self.output = output
        current = nil
        position = -1
    }

    func frame(at time: Double) throws -> CVPixelBuffer {
        let target = max(0, min(film.duration - interval, time)) + 0.00001
        if current == nil || target < position || target - position > 0.24 { try seek(to: target) }
        while current == nil || position + interval <= target {
            guard let sample = output?.copyNextSampleBuffer(), let image = sample.imageBuffer else { break }
            current = image
            position = sample.presentationTimeStamp.seconds
        }
        if let error = reader?.error { throw error }
        guard let current else { throw CargoError.message("Falta el fotograma de la referencia.") }
        return current
    }
}
