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

    func testClipAndLoop() async throws {
        let original = try Composition(seconds: 1.5, bpm: 100, seed: 32).makeTrack()
        let short = try original.segment(start: 0.5, seconds: 0.4)
        let loop = try original.segment(start: 0.5, seconds: 2.25)
        XCTAssertEqual(short.sound.duration, 0.4, accuracy: 0.0001)
        XCTAssertEqual(loop.sound.duration, 2.25, accuracy: 0.0001)
        XCTAssertEqual(original.sound.duration, 1.5)
        XCTAssertThrowsError(try original.segment(start: 1.5, seconds: 0.3))
        XCTAssertThrowsError(try original.segment(start: 0, seconds: -1))
        let wav = output("wav")
        try loop.saveWAV(to: wav)
        let saved = try Sound(url: wav)
        XCTAssertEqual(saved.peaks, loop.sound.peaks)
        // Each repetition starts at the chosen offset, not the beginning of the file.
        XCTAssertEqual(Array(saved.peaks[3..<116]), Array(saved.peaks[123..<236]))
        let movie = output("mp4")
        let logo = try LogoDesign(mode: .shape).makeLogo()
        let job = Export(
            sound: saved, emblem: try EmblemField(url: logo.url),
            settings: Settings(finish: .aurora, pattern: .spiral), size: 128, fps: 24)
        try job.save(to: movie, at: 0.2)
        let asset = AVURLAsset(url: movie)
        let duration = try await asset.load(.duration)
        let tracks = try await asset.loadTracks(withMediaType: .audio)
        XCTAssertEqual(duration.seconds, 2.25, accuracy: 0.001)
        XCTAssertEqual(tracks.count, 1)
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

    func testMaterialsAndWavePatterns() throws {
        let sound = try Sound(url: resource("Resonancia", "wav"))
        let gpu = try Renderer(sound: sound, emblem: EmblemField(url: Emblem.note.url))
        func pixels(_ settings: Settings) throws -> Data {
            let image = try gpu.snapshot(at: 0.61, size: 144, settings: settings)
            return try XCTUnwrap(image.dataProvider?.data) as Data
        }
        let materials = try Finish.allCases.map { try pixels(Settings(finish: $0)) }
        XCTAssertEqual(Set(materials).count, Finish.allCases.count)
        for family in Finish.Family.allCases {
            XCTAssertEqual(family.variants.map(\.variant), [0, 1, 2, 3])
            let finish = try XCTUnwrap(family.variants.first)
            let patterns = try WavePattern.allCases.map { try pixels(Settings(finish: finish, pattern: $0)) }
            XCTAssertEqual(Set(patterns).count, WavePattern.allCases.count)
            let mute = Settings(finish: finish, bands: .zero)
            XCTAssertEqual(try pixels(mute), try pixels(Settings(finish: finish, intensity: 0)))
            XCTAssertNotEqual(try pixels(Settings(finish: finish, rotation: 45)), patterns.first)
        }
    }

    func testProfileAssetsAndTiming() async throws {
        var tracks = Set<[Float]>()
        var families = Set<Finish.Family>()
        for scene in Profile.allCases {
            let track = try await scene.makeTrack()
            let sound = track.sound
            tracks.insert(sound.peaks)
            families.insert(scene.settings.finish.family)
            XCTAssertGreaterThan(sound.peaks.max() ?? 0, 0.01)
            XCTAssertTrue((0..<sound.duration).contains(scene.poster(for: sound)))
            let file = try scene.design?.makeLogo()
            let field = try withExtendedLifetime(file) { try EmblemField(url: file?.url ?? scene.emblem.url) }
            XCTAssertLessThan(field.distances.min()!, 0)
            guard scene.video != nil else {
                XCTAssertNil(track.film)
                continue
            }
            let film = try XCTUnwrap(track.film)
            XCTAssertEqual(film.duration, sound.duration, accuracy: 1 / 48000)
            var settings = scene.settings
            let gpu = try Renderer(sound: sound, emblem: field)
            func pixels(_ time: Double) throws -> Data {
                let frame = try gpu.snapshot(at: time, size: 144, settings: settings)
                return try XCTUnwrap(frame.dataProvider?.data) as Data
            }
            let poster = scene.poster(for: sound)
            let editable = try pixels(poster)
            settings.reference = film
            let original = try pixels(poster)
            XCTAssertNotEqual(editable, original)
            XCTAssertNotEqual(original, try pixels(0.19))
            _ = try pixels(sound.duration)
            XCTAssertEqual(original, try pixels(poster))
            let from = 0.12
            let cut = try track.segment(start: from, seconds: sound.duration + poster + 0.2)
            let cutGPU = try Renderer(sound: cut.sound, emblem: field)
            settings.referenceStart = from
            for t in [poster - from, poster - from + film.duration - from] {
                XCTAssertLessThan(t, cut.sound.duration)
                let image = try cutGPU.snapshot(at: t, size: 144, settings: settings)
                XCTAssertEqual(try XCTUnwrap(image.dataProvider?.data) as Data, original, "\(scene) at \(t)s")
            }
            settings.referenceStart = 0
            let movie = output("mp4")
            let job = Export(sound: sound, emblem: field, settings: settings, size: 144, fps: 30)
            try job.save(to: movie, at: 0)
            let saved = AVURLAsset(url: movie)
            let audio = try await saved.loadTracks(withMediaType: .audio)
            let duration = try await XCTUnwrap(audio.first).load(.timeRange).duration
            XCTAssertEqual(duration.seconds, sound.duration, accuracy: 0.002)
        }
        XCTAssertEqual(tracks.count, Profile.allCases.count)
        XCTAssertEqual(families, Set(Finish.Family.allCases))
    }

    @MainActor func testRestoreEditAfterProfiles() async throws {
        let studio = Studio()
        func prepared() async throws {
            for _ in 0..<500 where studio.loading { try await Task.sleep(for: .milliseconds(20)) }
            XCTAssertFalse(studio.loading)
            XCTAssertNil(studio.error)
        }
        studio.apply(.dive)
        try await prepared()
        studio.settings.rotation = 24
        studio.start = 1
        studio.seconds = 3
        studio.trim()
        try await prepared()
        studio.seek(1.7)
        let logo = studio.logo
        let audio = studio.track?.sound.url
        let source = studio.original?.sound.url
        let settings = studio.settings
        studio.apply(.youtube)
        try await prepared()
        XCTAssertTrue(studio.canRestoreEdit)
        studio.apply(.apple)
        try await prepared()
        XCTAssertEqual(studio.renderSettings.reference?.profile, Profile.apple.video == nil ? nil : .apple)
        studio.useOriginal = false
        XCTAssertNil(studio.renderSettings.reference)
        studio.restore()
        XCTAssertFalse(studio.canRestoreEdit)
        XCTAssertEqual(studio.settings, settings)
        XCTAssertEqual(studio.logo, logo)
        XCTAssertTrue(FileManager.default.fileExists(atPath: logo.path))
        XCTAssertEqual(studio.sound?.url, audio)
        XCTAssertEqual(studio.original?.sound.url, source)
        XCTAssertEqual(studio.time, 1.7)
        XCTAssertEqual(studio.duration, 3)
        studio.apply(.apple)
        try await prepared()
        studio.start = 0.4
        studio.seconds = 6
        studio.trim()
        try await prepared()
        XCTAssertEqual(studio.duration, 6)
        XCTAssertEqual(studio.profile, .apple)
        if Profile.apple.video != nil {
            XCTAssertEqual(studio.renderSettings.reference?.profile, .apple)
            XCTAssertEqual(studio.renderSettings.referenceStart, 0.4)
        }
        studio.settings.selectFamily(.sun)
        XCTAssertNil(studio.renderSettings.reference)
        XCTAssertEqual(studio.settings.finish, .corona)
        XCTAssertEqual(studio.settings.palette, .amber)
        XCTAssertEqual(
            studio.audioName, Profile.apple.video == nil ? "Cristal · 374" : Profile.apple.subtitle)
    }
}
