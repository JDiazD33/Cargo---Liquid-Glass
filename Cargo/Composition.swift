import AVFoundation

/// Keep a generated file alive while a player, an edit or an export still needs it.
final class ScratchFile {
    private static let folder = FileManager.default.temporaryDirectory
        .appendingPathComponent("Cargo-\(UUID().uuidString)", isDirectory: true)
    let url: URL
    init(_ ext: String) {
        try? FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        url = Self.folder.appendingPathComponent(UUID().uuidString).appendingPathExtension(ext)
    }
    deinit { try? FileManager.default.removeItem(at: url) }
    static func endSession() { try? FileManager.default.removeItem(at: folder) }
}

struct Track {
    let sound: Sound
    let name: String
    let temporary: ScratchFile?
    let film: ReferenceVideo?

    init(url: URL, name: String? = nil, temporary: ScratchFile? = nil, film: ReferenceVideo? = nil) throws {
        self.film = film
        self.temporary = temporary
        self.name = name ?? url.deletingPathExtension().lastPathComponent
        sound = try Sound(url: url)
    }

    /// Read the original on every edit. Never re-encode an earlier cut.
    func segment(start: Double, seconds: Double) throws -> Track {
        if start == 0 && seconds == sound.duration { return self }
        guard (0..<sound.duration).contains(start), seconds.isFinite, seconds > 0,
            seconds <= max(sound.duration, 600)
        else {
            throw CargoError.message("Revisa el inicio y la duración del fragmento.")
        }
        let file = ScratchFile("wav")
        try Self.writeWAV(from: sound.url, to: file.url, start: start, seconds: seconds, softenCuts: true)
        return try Track(url: file.url, name: name, temporary: file)
    }

    func saveWAV(to url: URL) throws {
        guard sound.url.standardizedFileURL != url.standardizedFileURL else {
            throw CargoError.message("Elige un destino diferente al audio original.")
        }
        let wav = temporary ?? ScratchFile("wav")
        if temporary == nil {
            try Self.writeWAV(from: sound.url, to: wav.url, start: 0, seconds: sound.duration)
        }
        try Task.checkCancellation()
        try Data(contentsOf: wav.url, options: .mappedIfSafe).write(to: url, options: .atomic)
    }

    static func writeWAV(
        from url: URL, to destination: URL, start: Double, seconds: Double,
        softenCuts: Bool = false
    ) throws {
        let source = try AVAudioFile(forReading: url)
        let format = source.processingFormat
        let rate = format.sampleRate
        let first = AVAudioFramePosition((start * rate).rounded())
        var left = AVAudioFramePosition((seconds * rate).rounded())
        guard first >= 0, first < source.length, left > 0,
            let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 16384)
        else {
            throw CargoError.message("El fragmento está vacío.")
        }
        let output = try waveFile(destination, rate: rate, channels: format.channelCount)
        source.framePosition = first
        let ramp = min(Int64(rate * 0.005), (source.length - first) / 3, left / 3)
        while left > 0 {
            try Task.checkCancellation()
            if source.framePosition >= source.length { source.framePosition = first }
            let position = source.framePosition
            let count = min(left, Int64(buffer.frameCapacity), source.length - source.framePosition)
            try source.read(into: buffer, frameCount: AVAudioFrameCount(count))
            guard buffer.frameLength > 0 else { throw CargoError.message("No se pudo completar el audio.") }
            // Short fades at the cut and every wrap, without changing the frame count.
            if softenCuts, ramp > 0, let channels = buffer.floatChannelData {
                let before = position - first
                let after = min(left, source.length - position)
                if before < ramp || after - count < ramp {
                    for i in 0..<Int(buffer.frameLength) {
                        let distance = min(before + Int64(i), after - 1 - Int64(i))
                        if distance >= ramp { continue }
                        let gain = Float(distance) / Float(ramp)
                        for channel in 0..<Int(format.channelCount) { channels[channel][i] *= gain }
                    }
                }
            }
            try output.write(from: buffer)
            left -= Int64(buffer.frameLength)
        }
    }

    static func waveFile(_ url: URL, rate: Double, channels: AVAudioChannelCount) throws -> AVAudioFile {
        try AVAudioFile(
            forWriting: url,
            settings: [
                AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate,
                AVNumberOfChannelsKey: Int(channels), AVLinearPCMBitDepthKey: 16,
                AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false,
            ])
    }
}

enum MusicStyle: String, CaseIterable, Codable {
    case crystal = "Cristal"
    case pulse = "Pulso"
    case haze = "Bruma"
    case dusk = "Ocaso"
    case arcade = "Arcade"
    case orbit = "Órbita"

    var instrument: Voice {
        switch self {
        case .crystal: return .bell
        case .pulse: return .pluck
        case .haze: return .pad
        case .dusk: return .keys
        case .arcade: return .chip
        case .orbit: return .mallet
        }
    }

    var symbol: String {
        switch self {
        case .crystal: return "sparkles"
        case .pulse: return "waveform.path.ecg"
        case .haze: return "cloud.fog"
        case .dusk: return "sunset"
        case .arcade: return "gamecontroller"
        case .orbit: return "circle.hexagongrid"
        }
    }
}

// SplitMix64 keeps the notes reproducible across sessions.
private struct SequenceRandom {
    var state: UInt64
    mutating func unit() -> Double {
        state &+= 0x9E37_79B9_7F4A_7C15
        var x = state
        x = (x ^ (x >> 30)) &* 0xBF58_476D_1CE4_E5B9
        x = (x ^ (x >> 27)) &* 0x94D0_49BB_1331_11EB
        return Double((x ^ (x >> 31)) >> 11) / 9_007_199_254_740_992
    }
    mutating func index(_ count: Int) -> Int { Int(unit() * Double(count)) }
}

enum Voice {
    case bass, bell, pluck, pad, keys, chip, mallet, kick, clap, hat
}

struct Composition: Equatable, Codable {
    var style = MusicStyle.crystal
    var seconds: Double = 10
    var bpm = 104
    var seed = 1
    var density: Double = 0.65
    var drums = true

    mutating func shuffle() {
        seed = (min(9999, max(1, seed)) + Int.random(in: 1...9998) - 1) % 9999 + 1
    }

    func makeTrack() throws -> Track {
        guard (1...180).contains(seconds), (50...190).contains(bpm), (1...9999).contains(seed),
            (0...1).contains(density)
        else { throw CargoError.message("Revisa los ajustes de la composición.") }
        let file = ScratchFile("wav")
        try compose(to: file.url)
        return try Track(url: file.url, name: "\(style.rawValue) · \(seed)", temporary: file)
    }

    private func compose(to url: URL) throws {
        let rate = 44100
        let count = Int((seconds * Double(rate)).rounded())
        let beat = 60 / Double(bpm)
        var rng = SequenceRandom(state: UInt64(seed))
        let root = [33, 35, 36, 38, 40, 42][rng.index(6)]
        let progressions = [[0, -4, 3, -2], [0, 3, -4, -2], [0, -2, -4, -2], [0, 5, -4, 3]]
        let changes = progressions[rng.index(progressions.count)]
        let motif = (0..<8).map { _ in rng.index(5) }
        var mix = [SIMD2<Float>](repeating: .zero, count: count)

        func note(_ voice: Voice, at start: Double, midi: Int, gain: Double, decay: Double, pan: Double = 0) {
            let first = Int(start * Double(rate))
            let end = min(count, first + Int(decay * 5.5 * Double(rate)))
            guard end > first else { return }
            let step = 2 * Double.pi * 440 * pow(2, Double(midi - 69) / 12) / Double(rate)
            let stereo = SIMD2<Float>(Float(sqrt(1 - pan)), Float(sqrt(1 + pan))) * Float(gain)
            let attack = voice == .pad ? 0.125 : (voice == .bass ? 0.014 : 0.003)
            let release = exp(-1 / (Double(rate) * decay))
            let rise = exp(-1 / (Double(rate) * attack))
            var env = 1.0
            var fade = 1.0
            var lastNoise = 0.0
            var noise = SequenceRandom(state: UInt64(first + seed))
            for i in first..<end {
                let x = Double(i - first) * step
                let y: Double
                switch voice {
                case .bass: y = sin(x) + 0.17 * sin(2 * x)
                case .bell: y = sin(x + 1.15 * env * sin(2.005 * x)) + 0.19 * sin(3.01 * x) * env
                case .pluck: y = sin(x) + 0.45 * env * sin(2 * x) + 0.21 * env * sin(4 * x)
                case .pad: y = 0.55 * sin(x) + 0.32 * sin(1.004 * x) + 0.24 * sin(0.995 * x)
                case .keys:
                    y = sin(x + 0.46 * env * sin(2 * x)) + 0.22 * sin(2.001 * x) + 0.1 * env * sin(7 * x)
                case .chip: y = sin(x) + 0.33 * sin(3 * x) + 0.20 * sin(5 * x) + 0.14 * sin(7 * x)
                case .mallet: y = sin(x) + 0.42 * env * sin(3.98 * x) + 0.12 * env * sin(7.3 * x)
                case .kick: y = sin(x + 15 * (1 - exp(-0.20 * x)))
                case .hat, .clap:
                    let n = noise.unit() * 2 - 1
                    y = voice == .hat ? n - lastNoise : n + 0.34 * sin(x)
                    lastNoise = n
                }
                mix[i] += stereo * Float(y * env * (1 - fade))
                env *= release
                fade *= rise
            }
        }

        let subdivisions = style == .arcade ? 4 : (style == .haze ? 1 : 2)
        let bar = 4 * subdivisions
        let stepTime = beat / Double(subdivisions)
        for step in 0..<Int(ceil(seconds / stepTime)) {
            try Task.checkCancellation()
            let slot = step % bar
            let shift = changes[(step / bar) % changes.count]
            let minor = shift == 0 || shift == 5
            let chord = [0, minor ? 3 : 4, 7, minor ? 10 : 11, 12]
            let start =
                0.035 + Double(step) * stepTime
                + (style == .dusk && !slot.isMultiple(of: 2) ? 0.075 * beat : 0)
            guard start < seconds - min(0.35, seconds * 0.12) else { break }
            let bass = root + shift
            if slot == 0 || (slot == bar / 2 && style != .haze) {
                note(.bass, at: start, midi: bass, gain: 0.33, decay: beat * (style == .haze ? 2.3 : 0.78))
            }
            if slot == 0 && [.haze, .dusk, .orbit].contains(style) {
                for (i, offset) in chord.prefix(3).enumerated() {
                    note(
                        style == .dusk ? .keys : .pad, at: start + 0.024 * Double(i),
                        midi: bass + 12 + offset,
                        gain: 0.099, decay: beat * 1.75, pan: Double(i - 1) * 0.55)
                }
            }
            if slot == 0 || rng.unit() < 0.08 + 0.89 * density {
                let degree = rng.unit() < 0.24 ? rng.index(chord.count) : motif[slot % motif.count]
                // Keep bell harmonics out of the piercing upper register.
                let high = (style == .crystal || style == .orbit) && bass + chord[degree] < 42 ? 36 : 24
                let amplitude = style == .crystal || style == .orbit ? 0.13 : 0.18
                let length = style == .haze ? 1.6 : (style == .arcade ? 0.19 : (style == .pulse ? 0.3 : 0.76))
                note(
                    style.instrument, at: start, midi: bass + high + chord[degree],
                    gain: amplitude * (0.80 + 0.48 * rng.unit()),
                    decay: length * beat, pan: rng.unit() * 1.15 - 0.575)
            }
            if drums {
                let strong = style == .pulse || style == .arcade
                let rhythm = strong ? 1.0 : 0.54
                if slot.isMultiple(of: subdivisions * (strong ? 1 : 2)) {
                    note(.kick, at: start, midi: 32, gain: 0.56 * rhythm, decay: 0.095)
                }
                if slot % (2 * subdivisions) == subdivisions {
                    note(.clap, at: start, midi: 54, gain: 0.128 * rhythm, decay: 0.055, pan: 0.12)
                }
                if slot % subdivisions != 0 && rng.unit() < density {
                    note(.hat, at: start, midi: 80, gain: 0.077 * rhythm, decay: 0.024, pan: -0.35)
                }
            }
        }

        let output = try Track.waveFile(url, rate: Double(rate), channels: 2)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: output.processingFormat, frameCapacity: 8192),
            let samples = buffer.floatChannelData
        else { throw CargoError.message("No se pudo sintetizar la pista.") }
        let delay = Int(beat * 0.75 * Double(rate))
        let echo: Float = style == .haze || style == .orbit ? 0.26 : 0.145
        let tail = Float(min(0.65, seconds * 0.18) * Double(rate))
        for base in stride(from: 0, to: count, by: Int(buffer.frameCapacity)) {
            try Task.checkCancellation()
            let frames = min(count - base, Int(buffer.frameCapacity))
            buffer.frameLength = AVAudioFrameCount(frames)
            for j in 0..<frames {
                let i = base + j
                if i >= delay {
                    let tap = mix[i - delay]
                    mix[i] += SIMD2(tap.y, tap.x) * echo
                }
                let volume = min(1, Float(count - i - 1) / tail)
                samples[0][j] = tanh(1.35 * mix[i].x) * volume
                samples[1][j] = tanh(1.35 * mix[i].y) * volume
            }
            try output.write(from: buffer)
        }
    }
}
