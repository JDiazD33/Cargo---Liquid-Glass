import AVFoundation
import SwiftUI
import UniformTypeIdentifiers

@MainActor final class Studio: ObservableObject {
    @Published var settings = Settings() {
        didSet {
            if oldValue != settings { profile = nil }
        }
    }
    @Published private(set) var profile: Profile?
    @Published var useOriginal = false
    private var appliedStart = 0.0
    var renderSettings: Settings {
        var result = settings
        if useOriginal, profile != nil {
            result.reference = original?.film
            result.referenceStart = appliedStart
        }
        return result
    }
    private var restoreEdit: (() -> Void)?
    var canRestoreEdit: Bool { restoreEdit != nil }
    @Published private(set) var track: Track?
    private(set) var original: Track?
    var sound: Sound? { track?.sound }
    @Published var composition = Composition(seed: .random(in: 1...9999))
    @Published var start: Double = 0
    @Published var seconds: Double = 6
    @Published private(set) var design = LogoDesign()
    private var createdLogo: ScratchFile?
    var isCreatedLogo: Bool { createdLogo?.url == logo }
    var logoName: String {
        if isCreatedLogo { return design.title }
        return Emblem.allCases.first { $0.url == logo }?.rawValue
            ?? logo.deletingPathExtension().lastPathComponent
    }
    @Published private(set) var logo = Emblem.cargo.url
    @Published private(set) var renderer: Renderer?
    @Published private(set) var time = 0.0
    @Published private(set) var playing = false
    @Published private(set) var loading = false
    @Published private(set) var progress: Double?
    @Published var looping = true
    @Published var size = 1080
    @Published var fps = 60
    @Published var error: String?
    @Published var saved: URL?
    private var thumbnails: [URL: NSImage] = [:]
    func thumbnail(_ url: URL) -> NSImage? {
        if let cached = thumbnails[url] { return cached }
        let icon = NSImage(contentsOf: url)
        thumbnails[url] = icon
        return icon
    }
    private var player: AVAudioPlayer?
    private var field: EmblemField?
    private var poster = true
    private var timer: Timer?
    private var exportTask: Task<Void, Never>?
    private var loadTask: Task<(Track, EmblemField, Renderer), Error>?
    var busy: Bool { loading || progress != nil }
    var duration: Double { sound?.duration ?? 0 }
    var audioName: String { track?.name ?? "Resonancia" }
    var sourceDuration: Double { original?.sound.duration ?? duration }

    func apply(_ scene: Profile) {
        guard !busy else { return }
        do {
            let art = try scene.design.map { ($0, try $0.makeLogo()) }
            prepare(
                audio: { try await scene.makeTrack() }, image: art?.1.url ?? scene.emblem.url,
                artwork: art, scene: scene)
        } catch { self.error = error.localizedDescription }
    }

    // Keep one pre-gallery edit alive, including temporary files and the uncut audio.
    private func rememberEdit() {
        guard track != nil, profile == nil || track?.sound.url != original?.sound.url else { return }
        restoreEdit = {
            [
                weak self, settings, logo, createdLogo, design, original, track, field,
                renderer, player, time, poster, start, seconds, composition, profile,
                useOriginal, appliedStart
            ] in
            guard let self else { return }
            self.settings = settings
            self.profile = profile
            self.useOriginal = useOriginal
            self.appliedStart = appliedStart
            self.logo = logo
            self.createdLogo = createdLogo
            self.design = design
            self.original = original
            self.track = track
            self.field = field
            self.renderer = renderer
            self.player = player
            self.time = time
            self.poster = poster
            self.start = start
            self.seconds = seconds
            self.composition = composition
        }
    }

    func restore() {
        guard !busy, let restoreEdit else { return }
        pause()
        self.restoreEdit = nil
        restoreEdit()
    }

    func generate(variation: Bool) {
        if variation { composition.shuffle() }
        let score = composition
        prepare(audio: { try score.makeTrack() })
    }

    func trim(reset: Bool = false) {
        guard let source = original else { return }
        let from = reset ? 0 : start
        let length = reset ? source.sound.duration : seconds
        prepare(audio: { try source.segment(start: from, seconds: length) }, clipStart: from)
    }

    func create(_ draft: LogoDesign) {
        do {
            let file = try draft.makeLogo()
            prepare(image: file.url, artwork: (draft, file))
        } catch { self.error = error.localizedDescription }
    }

    func load(audio: URL? = nil, image: URL? = nil) {
        if let audio {
            prepare(audio: { try Track(url: audio) }, image: image)
        } else {
            prepare(image: image)
        }
    }

    private func prepare(
        audio: (@Sendable () async throws -> Track)? = nil, image: URL? = nil,
        artwork: (LogoDesign, ScratchFile)? = nil, clipStart: Double? = nil, scene: Profile? = nil
    ) {
        guard !busy else { return }
        pause()
        loading = true
        saved = nil
        let previous = track
        let previousField = field
        let nextLogo = image ?? logo
        let task = Task.detached(priority: .userInitiated) {
            let next = try await audio?() ?? previous ?? Track(url: resource("Resonancia", "wav"))
            try Task.checkCancellation()
            let shape = try image.map(EmblemField.init) ?? previousField ?? EmblemField(url: nextLogo)
            try Task.checkCancellation()
            return (next, shape, try Renderer(sound: next.sound, emblem: shape))
        }
        loadTask = task
        Task {
            defer {
                loading = false
                loadTask = nil
            }
            do {
                let (track, shape, gpu) = try await task.value
                guard !task.isCancelled else { return }
                if audio != nil || previous == nil {
                    let next = try AVAudioPlayer(contentsOf: track.sound.url)
                    next.prepareToPlay()
                    if scene != nil { rememberEdit() }
                    player = next
                    poster = true
                    time = scene?.poster(for: track.sound) ?? track.sound.posterTime
                    if clipStart == nil { original = track }
                    start = clipStart ?? 0
                    appliedStart = start
                    seconds = track.sound.duration
                }
                self.track = track
                field = shape
                if image != nil {
                    thumbnails = thumbnails.filter { item in Emblem.allCases.contains { $0.url == item.key } }
                    createdLogo = artwork?.1
                    if let artwork { design = artwork.0 }
                }
                if let scene {
                    settings = scene.settings
                    composition = scene.score
                }
                if clipStart == nil {
                    profile = scene
                    useOriginal = scene != nil && track.film != nil
                }
                logo = nextLogo
                renderer = gpu
            } catch is CancellationError {} catch { self.error = error.localizedDescription }
        }
    }

    func choose(audio: Bool) {
        pause()
        let panel = NSOpenPanel()
        panel.title = audio ? "Abrir audio" : "Abrir logo"
        panel.allowedContentTypes = audio ? [.audio] : [.png, .jpeg, .tiff, .heic]
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            if audio { load(audio: url) } else { load(image: url) }
        }
    }

    func toggle() {
        guard let player, !busy else { return }
        if playing {
            pause()
            return
        }
        if poster || time >= duration - 0.005 { time = 0 }
        poster = false
        player.currentTime = time
        player.numberOfLoops = looping ? -1 : 0
        playing = player.play()
        guard playing else {
            error = "No se pudo reproducir la pista."
            return
        }
        let clock = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(clock, forMode: .common)
        timer = clock
    }

    private func tick() {
        guard let player, playing else { return }
        if player.isPlaying {
            time = min(duration, player.currentTime)
        } else {
            pause()
            time = duration
        }
    }

    func pause() {
        timer?.invalidate()
        timer = nil
        player?.pause()
        playing = false
    }

    func loop() {
        looping.toggle()
        player?.numberOfLoops = looping ? -1 : 0
    }

    func seek(_ t: Double) {
        poster = false
        time = max(0, min(duration, t))
        player?.currentTime = time
    }

    func cancel() {
        exportTask?.cancel()
        loadTask?.cancel()
    }

    func export(_ ext: String) {
        guard let track, let field, !busy else { return }
        let sound = track.sound
        pause()
        let panel = NSSavePanel()
        let types: [String: UTType] = [
            "png": .png, "mask": .png, "wav": .wav, "mov": .quickTimeMovie, "mp4": .mpeg4Movie,
        ]
        guard let type = types[ext] else { return }
        panel.allowedContentTypes = [type]
        panel.nameFieldStringValue =
            switch ext {
            case "mask": "Cargo · Logo.png"
            case "wav": "\(audioName) · Cargo.wav"
            default: "Cargo · \(settings.lightName).\(ext)"
            }
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard url.standardizedFileURL != logo.standardizedFileURL,
            url.standardizedFileURL != original?.sound.url.standardizedFileURL
        else {
            error = "Elige un destino diferente al archivo original."
            return
        }
        if ext == "mask" {
            do {
                try Data(contentsOf: logo).write(to: url, options: .atomic)
                saved = url
            } catch { self.error = error.localizedDescription }
            return
        }
        let job = Export(sound: sound, emblem: field, settings: renderSettings, size: size, fps: fps)
        let position = time
        progress = 0
        saved = nil
        let operation = Task.detached(priority: .userInitiated) { [weak self] in
            if ext == "wav" {
                try track.saveWAV(to: url)
                return
            }
            try job.save(to: url, at: position) { [weak self] value in
                Task { @MainActor in
                    if self?.progress != nil { self?.progress = value }
                }
            }
        }
        exportTask = Task {
            defer {
                progress = nil
                exportTask = nil
            }
            do {
                try await withTaskCancellationHandler {
                    try await operation.value
                } onCancel: {
                    operation.cancel()
                }
                saved = url
            } catch is CancellationError {} catch { self.error = error.localizedDescription }
        }
    }
}
