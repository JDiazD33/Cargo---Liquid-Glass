import AVFoundation
import XCTest

@testable import Cargo

final class CargoTests: XCTestCase {
    private func output(_ ext: String) -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString).appendingPathExtension(ext)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private func tone(_ hz: Double) throws -> Sound {
        let url = output("wav")
        let rate = 44100.0
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2))
        let pcm = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 44100))
        pcm.frameLength = pcm.frameCapacity
        let channels = try XCTUnwrap(pcm.floatChannelData)
        for i in 0..<Int(pcm.frameLength) {
            let value = i < 8820 ? Float(0) : Float(0.45 * sin(Double(i) * 2 * Double.pi * hz / rate))
            channels[0][i] = value
            channels[1][i] = -value
        }
        do {
            let file = try AVAudioFile(forWriting: url, settings: format.settings)
            try file.write(from: pcm)
        }
        return try Sound(url: url)
    }

    func testSilenceAndBandSeparation() throws {
        let silent = try tone(0)
        XCTAssertTrue(silent.waves.allSatisfy { $0 == .zero })
        XCTAssertEqual(silent.energy(at: silent.duration), 0)
        for (band, hz) in [60.0, 440, 1700, 7000].enumerated() {
            let signal = try tone(hz)
            XCTAssertEqual(signal.energy(at: 0.1), 0)
            XCTAssertGreaterThan(signal.energy(at: 0.7), 0.5)
            XCTAssertEqual(signal.waves.count, 120)
            XCTAssertTrue(signal.waves.prefix(20).allSatisfy { $0 == .zero })
            let levels = (0..<4).map { channel in
                signal.waves.suffix(60).map { abs($0[channel]) }.max() ?? 0
            }
            XCTAssertEqual(levels.firstIndex(of: levels.max()!), band)
            XCTAssertGreaterThan(levels[band], 0.5)
        }
    }

    func testEmblems() throws {
        for logo in Emblem.allCases {
            let field = try EmblemField(url: logo.url).distances
            XCTAssertLessThan(field.min()!, 0)
            XCTAssertGreaterThan(field[0], 0)
        }
        XCTAssertThrowsError(try EmblemField(url: resource("Resonancia", "wav")))
    }

    func testSeekingAndIntensity() throws {
        let sound = try Sound(url: resource("Resonancia", "wav"))
        let gpu = try Renderer(sound: sound, emblem: EmblemField(url: Emblem.cargo.url))
        for finish in Finish.allCases {
            func pixels(_ t: Double, _ strength: Float) throws -> Data {
                let settings = Settings(finish: finish, intensity: strength)
                let frame = try gpu.snapshot(at: t, size: 256, settings: settings)
                return try XCTUnwrap(frame.dataProvider?.data) as Data
            }
            let a = try pixels(0.5, 1)
            XCTAssertNotEqual(try pixels(1.2, 1), a)
            XCTAssertEqual(try pixels(0.5, 1), a)
            XCTAssertEqual(try pixels(0.5, 0), try pixels(1.2, 0))
            XCTAssertEqual(try pixels(0, 1), try pixels(0.5, 0))
        }
    }

    func testColorAndPNGExport() throws {
        let sound = try Sound(url: resource("Resonancia", "wav"))
        let field = try EmblemField(url: Emblem.cargo.url)
        let url = output("png")
        func png(_ settings: Settings) throws -> Data {
            let job = Export(sound: sound, emblem: field, settings: settings, size: 128, fps: 60)
            try job.save(to: url, at: 0.75)
            let data = try Data(contentsOf: url)
            XCTAssertEqual(Array(data.prefix(8)), [137, 80, 78, 71, 13, 10, 26, 10])
            return data
        }
        let blue = try png(Settings())
        let red = try png(Settings(palette: .cherry))
        let green = try png(Settings(customLight: [0.03, 1, 0.28, 1]))
        XCTAssertNotEqual(blue, red)
        XCTAssertNotEqual(blue, green)
        XCTAssertNotEqual(red, green)
        let prism = try png(Settings(finish: .prism))
        XCTAssertNotEqual(prism, blue)
        XCTAssertNotEqual(prism, try png(Settings(finish: .prism, palette: .cherry)))
    }

    func testExportWithSound() async throws {
        let sound = try Sound(url: resource("Resonancia", "wav"))
        let field = try EmblemField(url: Emblem.cargo.url)
        let job = Export(sound: sound, emblem: field, settings: Settings(), size: 256, fps: 30)
        for ext in ["mp4", "mov"] {
            let url = output(ext)
            try job.save(to: url, at: 0, duration: 0.5)
            let asset = AVURLAsset(url: url)
            let video = try await asset.loadTracks(withMediaType: .video)
            let audio = try await asset.loadTracks(withMediaType: .audio)
            let duration = try await asset.load(.duration)
            XCTAssertEqual(video.count, 1)
            XCTAssertEqual(audio.count, 1)
            XCTAssertEqual(duration.seconds, 0.5, accuracy: 0.034)
            let track = try XCTUnwrap(video.first)
            let rate = try await track.load(.nominalFrameRate)
            let size = try await track.load(.naturalSize)
            XCTAssertEqual(rate, 30, accuracy: 0.5)
            XCTAssertEqual(size, CGSize(width: 256, height: 256))
        }
    }

    func testMusicVariations() throws {
        var score = Composition(seconds: 2.25, bpm: 120, seed: 72)
        let first = try score.makeTrack()
        XCTAssertEqual(first.sound.duration, 2.25, accuracy: 0.0001)
        XCTAssertEqual(first.sound.peaks, try score.makeTrack().sound.peaks)
        score.shuffle()
        XCTAssertNotEqual(score.seed, 72)
        score.seed = 84
        XCTAssertNotEqual(first.sound.peaks, try score.makeTrack().sound.peaks)
        var styles = Set<[Float]>()
        for style in MusicStyle.allCases {
            score.style = style
            let sound = try score.makeTrack().sound
            XCTAssertGreaterThan(sound.peaks.max() ?? 0, 0.06)
            XCTAssertTrue(sound.peaks.allSatisfy { $0.isFinite && $0 <= 1 })
            styles.insert(sound.peaks)
        }
        XCTAssertEqual(styles.count, MusicStyle.allCases.count)
        score.seconds = 0
        XCTAssertThrowsError(try score.makeTrack())
    }

    @MainActor func testLogoCreator() throws {
        var designs = Mark.allCases.map { LogoDesign(mark: $0) }
        designs.append(LogoDesign(mode: .shape))
        for face in LogoDesign.Lettering.allCases {
            designs.append(LogoDesign(mode: .text, text: "JD", face: face))
        }
        var sketch = LogoDesign(mode: .sketch)
        XCTAssertNil(sketch.mask(size: 128))
        sketch.strokes = [Stroke(points: [CGPoint(x: 100, y: 200), CGPoint(x: 900, y: 700)], width: 90)]
        designs.append(sketch)
        var masks = Set<Data>()
        for design in designs {
            let pixels = try XCTUnwrap(design.mask(size: 128)?.dataProvider?.data) as Data
            let alpha = stride(from: 3, to: pixels.count, by: 4).map { pixels[$0] }
            XCTAssertTrue(alpha.contains(0), design.title)
            XCTAssertTrue(alpha.contains(255), design.title)
            masks.insert(pixels)
        }
        XCTAssertEqual(masks.count, designs.count)
        XCTAssertFalse(LogoDesign(mode: .text, text: "   ").valid)
    }
}
