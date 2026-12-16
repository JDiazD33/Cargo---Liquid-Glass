import AVFoundation
import Accelerate
import Foundation

enum CargoError: LocalizedError {
    case message(String)
    var errorDescription: String? {
        switch self {
        case .message(let text): return text
        }
    }
}

/// A seekable signal. All movie and preview frame rates sample the same clock.
struct Sound {
    static let ticks = 120
    let url: URL
    let duration: Double
    let waves: [SIMD4<Float>]
    private let envelope: [Float]
    private let levelsByBand: [SIMD4<Float>]
    private let accumulated: [SIMD4<Float>]
    let peaks: [Float]

    // Integrate the energy once. A jump in the timeline lands on the same
    // current or flame as continuous playback, including after a silent gap.
    func flow(at time: Double, bands: SIMD4<Float>) -> Float {
        let tick = min(max(0, time * Double(Self.ticks)), Double(accumulated.count - 1))
        let i = Int(tick)
        let from = accumulated[i]
        let to = accumulated[min(i + 1, accumulated.count - 1)]
        return ((from + (to - from) * Float(tick - Double(i))) * bands).sum()
    }

    // The size of the flares follows sustained energy, independent of wave phase.
    func energy(at time: Double, bands: SIMD4<Float> = .init(repeating: 1)) -> Float {
        let tick = min(max(0, time * Double(Self.ticks)), Double(levelsByBand.count - 1))
        let i = Int(tick)
        let j = min(i + 1, levelsByBand.count - 1)
        let fraction = Float(tick - Double(i))
        let base = envelope[i] + fraction * (envelope[j] - envelope[i])
        if bands == .init(repeating: 1) { return base }
        let power = levelsByBand[i] + fraction * (levelsByBand[j] - levelsByBand[i])
        let weighted = (power * bands * bands).sum()
        return base * sqrt(max(0, weighted) / max(1e-12, power.sum()))
    }

    var posterTime: Double {
        guard let peak = peaks.max(), peak > 0,
            let first = peaks.firstIndex(where: { $0 > 0.76 * peak })
        else { return 0 }
        return min(duration * 0.8, Double(first) * duration / Double(peaks.count) + 0.36)
    }

    init(url: URL) throws {
        let file = try AVAudioFile(forReading: url)
        let format = file.processingFormat
        let rate = format.sampleRate
        guard file.length > 0, rate >= 8000, rate <= 384000, format.channelCount > 0 else {
            throw CargoError.message("El archivo no contiene audio compatible.")
        }
        self.url = url
        duration = Double(file.length) / rate
        // Keep roughly 85 ms in the FFT, even at high sample rates.
        let logN = vDSP_Length(max(10, round(log2(rate * 0.085))))
        let n = 1 << logN
        guard let setup = vDSP_create_fftsetup(logN, FFTRadix(kFFTRadix2)),
            let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 16384)
        else {
            throw CargoError.message("No se pudo iniciar el análisis de audio.")
        }
        defer { vDSP_destroy_fftsetup(setup) }
        var hann = [Float](repeating: 0, count: n)
        vDSP_hann_window(&hann, vDSP_Length(n), Int32(vDSP_HANN_DENORM))
        var real = hann
        var imag = hann
        var history = hann
        var bands = [SIMD4<Float>]()
        var pitches = [SIMD4<Float>]()
        var levels = [Float]()
        let hz = Float(rate) / Float(n)
        let edges = [24, 160, 720, 3200, 16000].map { min(n / 2, max(1, Int(round(Float($0) / hz)))) }
        // Use the loudest channel in each block to retain out-of-phase stereo bass.
        // Channel powers remain independent of the export, which uses the original.
        var cursor = 0
        var available = 0
        var channel = 0
        var consumed = 0
        history = [Float](repeating: 0, count: n)
        for tick in 0..<Int(ceil(duration * Double(Self.ticks))) {
            if tick % 120 == 0 { try Task.checkCancellation() }
            let center = Int((Double(tick) * rate / Double(Self.ticks)).rounded())
            let target = center + n / 2
            var peak: Float = 0
            while consumed < target {
                if cursor == available && file.framePosition < file.length {
                    try file.read(into: buffer)
                    available = Int(buffer.frameLength)
                    cursor = 0
                    guard available > 0, let channels = buffer.floatChannelData else {
                        throw CargoError.message("No se pudo decodificar la pista completa.")
                    }
                    var best: Float = -1
                    for c in 0..<Int(format.channelCount) {
                        var power: Float = 0
                        vDSP_svesq(channels[c], 1, &power, vDSP_Length(available))
                        if power > best {
                            best = power
                            channel = c
                        }
                    }
                }
                var sample: Float = 0
                if cursor < available {
                    sample = buffer.floatChannelData![channel][cursor]
                    cursor += 1
                }
                history[consumed % n] = sample.isFinite ? sample : 0
                consumed += 1
            }
            let halfHop = Int(rate / Double(Self.ticks) / 2) + 1
            for i in 0..<n {
                let sample = history[(target + i) % n]
                if abs(i - n / 2) <= halfHop { peak = max(peak, abs(sample)) }
                real[i] = sample * hann[i]
                imag[i] = 0
            }
            levels.append(peak)
            real.withUnsafeMutableBufferPointer { r in
                imag.withUnsafeMutableBufferPointer { m in
                    var split = DSPSplitComplex(realp: r.baseAddress!, imagp: m.baseAddress!)
                    vDSP_fft_zip(setup, &split, 1, logN, FFTDirection(FFT_FORWARD))
                }
            }
            var energy = SIMD4<Float>.zero
            var frequency = energy
            for band in 0..<4 {
                var strongest: Float = 0
                for k in edges[band]..<edges[band + 1] {
                    let power = real[k] * real[k] + imag[k] * imag[k]
                    energy[band] += power
                    if power > strongest {
                        strongest = power
                        frequency[band] = Float(k) * hz
                    }
                }
                energy[band] = sqrt(energy[band]) / Float(n)
            }
            bands.append(energy)
            pitches.append(frequency)
        }
        // Keep timeline drawing bounded for an entire song.
        let strideSize = max(1, (levels.count + 2047) / 2048)
        self.peaks = stride(from: 0, to: levels.count, by: strideSize).map { start in
            levels[start..<min(start + strideSize, levels.count)].max() ?? 0
        }
        (waves, envelope, levelsByBand) = Self.drive(bands, pitches, levels)
        var integral = SIMD4<Double>.zero
        accumulated = levelsByBand.map { power in
            let magnitude = sqrt(max(1e-12, Double(power.sum())))
            integral += SIMD4<Double>(power) / (magnitude * Double(Self.ticks))
            return SIMD4<Float>(integral)
        }
    }

    private static func drive(
        _ bands: [SIMD4<Float>], _ pitches: [SIMD4<Float>],
        _ peaks: [Float]
    ) -> (waves: [SIMD4<Float>], envelope: [Float], power: [SIMD4<Float>]) {
        // A common reference preserves the relative dynamics between bands.
        let sorted = bands.map { $0.max() }.sorted()
        let reference = max(0.002, sorted[Int(0.94 * Double(sorted.count))], 0.24 * sorted.last!)
        let gain = SIMD4<Float>(1.0, 1.15, 1.65, 2.0) / reference
        var phase = SIMD4<Double>(0.1, 1.1, 0.6, 2.7)
        var envelope = SIMD4<Float>.zero
        var hz = SIMD4<Float>(72, 330, 1500, 6000)
        let bases = SIMD4<Float>(4.1, 6.6, 9.2, 12.0)
        let centers = hz
        var result = [SIMD4<Float>]()
        var levels = [Float]()
        var level: Float = 0
        var powerByBand = [SIMD4<Float>]()
        var smoothedPower = SIMD4<Float>.zero
        var previous = SIMD4<Float>.zero
        var impact: Float = 0
        for i in bands.indices {
            let raw = bands[i] * gain
            var output = SIMD4<Float>.zero
            var flux: Float = 0
            for b in 0..<4 {
                // Gate FFT leakage before the first attack, then let the surface settle.
                let target = peaks[i] < 0.0001 ? 0 : tanh(1.25 * raw[b])
                flux += max(0, target - previous[b])
                previous[b] = target
                let blend: Float = target > envelope[b] ? 0.48 : 0.054
                envelope[b] += blend * (target - envelope[b])
                if envelope[b] < 0.0003 { envelope[b] = 0 }
                if target > 0.025 { hz[b] += 0.14 * (pitches[i][b] - hz[b]) }
                let visible = bases[b] * pow(max(0.25, hz[b] / centers[b]), 0.32)
                phase[b] += 2 * .pi * Double(visible) / Double(Self.ticks)
                output[b] = envelope[b] * Float(sin(phase[b]))
            }
            impact = min(1, 0.86 * impact + flux)
            // Give the meniscus time to rise even on very short transients.
            let power = envelope * envelope
            level += 0.19 * (min(1, sqrt(power.sum())) - level)
            smoothedPower += 0.19 * (power - smoothedPower)
            powerByBand.append(smoothedPower)
            levels.append(level)
            output.w += 0.75 * impact
            result.append(output)
        }
        return (result, levels, powerByBand)
    }
}
