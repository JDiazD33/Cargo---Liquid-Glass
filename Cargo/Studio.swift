import AVFoundation
import SwiftUI
import UniformTypeIdentifiers

@MainActor final class Studio: ObservableObject {
    private let store: ProfileStore
    @Published private(set) var savedProfiles: Set<Profile>
    @Published private(set) var dirty = false
    @Published private(set) var mode: SceneMode = .logo
    @Published var intro = Profile.cargo.intro {
        didSet { if oldValue != intro { dirty = true } }
    }
    @Published var settings = Settings() {
        didSet {
            guard oldValue != settings else { return }
            if mode == .original { mode = .logo }
            dirty = true
        }
    }
    @Published private(set) var profile: Profile?
    private var appliedStart = 0.0
    private var profileAudio = true
    var renderSettings: Settings {
        var result = settings
        switch mode {
        case .original:
            result.reference = original?.film
            result.referenceStart = appliedStart
        case .intro: result.intro = intro
        case .logo: break
        }
        return result
    }

    init(store: ProfileStore = ProfileStore()) {
        self.store = store
        savedProfiles = Set(Profile.allCases.filter(store.contains))
    }

    private var drafts: [Profile: () -> Void] = [:]
    private var lastEdit: Profile?
    var canRestoreEdit: Bool { lastEdit != nil && lastEdit != profile }
    var hasReference: Bool { original?.film != nil }
    var changeTime: Double { intro.changeAt * duration }
    var logoTime: Double { min(changeTime * 0.8, max(0.72, sound?.posterTime ?? 0)) }
    func select(_ mode: SceneMode) {
        guard !busy, let sound, self.mode != mode, mode != .original || hasReference else { return }
        self.mode = mode
        dirty = true
        if !playing {
            preview(at: mode == .intro ? duration : profile?.poster(for: sound) ?? 0)
        }
    }

    func preview(at position: Double) {
        pause()
        seek(position)
        poster = true
    }

    func playFromStart() {
        pause()
        poster = true
        toggle()
    }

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
    private var loadTask: Task<(Track, Track, EmblemField, Renderer), Error>?
    private var saveTask: Task<Void, Error>?
    var saving: Bool { saveTask != nil }
    var busy: Bool { loading || progress != nil }
    var duration: Double { sound?.duration ?? 0 }
    var audioName: String { track?.name ?? "Resonancia" }
    var sourceDuration: Double { original?.sound.duration ?? duration }

    func apply(_ scene: Profile, reset: Bool = false) {
        guard !busy, scene != profile || reset else { return }
        pause()
        if !reset, let restore = drafts.removeValue(forKey: scene) {
            rememberEdit()
            restore()
            saved = nil
            return
        }
        do {
            var edit: ProfileEdit?
            if !reset {
                do { edit = try store.load(scene) } catch {
                    self.error = "No se pudo abrir la edición guardada. " + error.localizedDescription
                }
            }
            let asset = edit?.logo ?? scene.design.map(ProfileEdit.Logo.design) ?? .emblem(scene.emblem)
            let image: URL
            var art: (LogoDesign, ScratchFile)?
            switch asset {
            case .emblem(let emblem): image = emblem.url
            case .image(let url): image = url
            case .design(let design):
                let file = try design.makeLogo()
                art = (design, file)
                image = file.url
            }
            let audio = edit?.audio
            prepare(
                audio: {
                    if let audio { return try Track(url: audio.url, name: audio.name) }
                    return try await scene.makeTrack()
                }, image: image, artwork: art, scene: scene, edit: edit)
        } catch { self.error = error.localizedDescription }
    }

    func saveProfile() {
        guard !busy, let profile, let original, let track else { return }
        guard intro.valid else {
            error = "Añade un nombre o un ícono de cierre en Intro."
            return
        }
        let asset: ProfileEdit.Logo
        if let emblem = Emblem.allCases.first(where: { $0.url == logo }) {
            asset = .emblem(emblem)
        } else {
            asset = isCreatedLogo ? .design(design) : .image(logo)
        }
        let edit = ProfileEdit(
            settings: settings, mode: mode, intro: intro, logo: asset, composition: composition,
            audio: profileAudio ? nil : .init(url: original.sound.url, name: original.name),
            start: appliedStart, length: track.sound.url == original.sound.url ? nil : duration)
        let task = Task.detached(priority: .userInitiated) { [store] in try store.save(edit, for: profile) }
        saveTask = task
        loading = true
        Task {
            defer {
                loading = false
                saveTask = nil
            }
            do {
                try await task.value
                savedProfiles.insert(profile)
                dirty = false
            } catch is CancellationError {} catch { self.error = error.localizedDescription }
        }
    }

    // A paused session per edited profile keeps generated files alive across switches.
    private func rememberEdit() {
        guard let profile, dirty || savedProfiles.contains(profile) else { return }
        if dirty { lastEdit = profile }
        renderer?.discardSurfaces()
        drafts[profile] = {
            [
                weak self, settings, logo, createdLogo, design, original, track, field,
                renderer, player, time, poster, start, seconds, composition, profile,
                mode, intro, appliedStart, profileAudio, dirty
            ] in
            guard let self else { return }
            self.settings = settings
            self.profile = profile
            self.mode = mode
            self.intro = intro
            self.profileAudio = profileAudio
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
            self.dirty = dirty
        }
    }

    func restore() {
        guard !busy, let lastEdit else { return }
        apply(lastEdit)
        self.lastEdit = nil
    }

    func useProfileAudio() {
        guard let profile else { return }
        prepare(audio: { try await profile.makeTrack() }, restoringAudio: true)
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
        artwork: (LogoDesign, ScratchFile)? = nil, clipStart: Double? = nil, scene: Profile? = nil,
        edit: ProfileEdit? = nil, restoringAudio: Bool = false
    ) {
        guard !busy else { return }
        pause()
        loading = true
        saved = nil
        let previous = track
        let previousField = field
        let nextLogo = image ?? logo
        let task = Task.detached(priority: .userInitiated) {
            let source = try await audio?() ?? previous ?? Track(url: resource("Resonancia", "wav"))
            let next: Track
            if let edit, let length = edit.length {
                next = try source.segment(start: edit.start, seconds: length)
            } else {
                next = source
            }
            try Task.checkCancellation()
            let shape = try image.map(EmblemField.init) ?? previousField ?? EmblemField(url: nextLogo)
            try Task.checkCancellation()
            return (source, next, shape, try Renderer(sound: next.sound, emblem: shape))
        }
        loadTask = task
        Task {
            defer {
                loading = false
                loadTask = nil
            }
            do {
                let (source, track, shape, gpu) = try await task.value
                guard !task.isCancelled else { return }
                if audio != nil || previous == nil {
                    let next = try AVAudioPlayer(contentsOf: track.sound.url)
                    next.prepareToPlay()
                    if let scene, scene != profile { rememberEdit() }
                    player = next
                    poster = true
                    time = scene?.poster(for: track.sound) ?? track.sound.posterTime
                    if clipStart == nil {
                        original = source
                        profileAudio = scene != nil ? edit?.audio == nil : restoringAudio
                    }
                    start = edit?.start ?? clipStart ?? 0
                    appliedStart = start
                    seconds = track.sound.duration
                }
                self.track = track
                field = shape
                if image != nil {
                    thumbnails = thumbnails.filter { item in Emblem.allCases.contains { $0.url == item.key } }
                    createdLogo = artwork?.1
                    design = artwork?.0 ?? LogoDesign()
                }
                if let scene {
                    settings = edit?.settings ?? scene.settings
                    intro = edit?.intro ?? scene.intro
                    composition = edit?.composition ?? scene.score
                    profile = scene
                    mode = edit?.mode ?? (hasReference ? .original : .logo)
                    if mode == .original && !hasReference { mode = .logo }
                    dirty = edit == nil && savedProfiles.contains(scene)
                    if mode == .intro { time = duration }
                } else {
                    if clipStart == nil && mode == .original { mode = .logo }
                    dirty = true
                    if mode == .intro { preview(at: logoTime) }
                }
                logo = nextLogo
                renderer = gpu
            } catch is CancellationError {} catch { self.error = error.localizedDescription }
        }
    }

    func choose(audio: Bool, closing: Bool = false) {
        pause()
        let panel = NSOpenPanel()
        panel.title = audio ? "Abrir audio" : (closing ? "Ícono de cierre" : "Abrir logo")
        panel.allowedContentTypes = audio ? [.audio] : [.png, .jpeg, .tiff, .heic]
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            if closing {
                do {
                    _ = try LogoMask(url: url)
                    intro.icon = .image(url)
                    preview(at: duration)
                } catch { self.error = error.localizedDescription }
            } else if audio {
                load(audio: url)
            } else {
                load(image: url)
            }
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
        saveTask?.cancel()
    }

    func export(_ ext: String) {
        guard let track, let field, !busy else { return }
        let sound = track.sound
        if mode == .intro && !intro.valid && ext != "mask" && ext != "wav" {
            error = "Añade un nombre o un ícono de cierre en Intro."
            return
        }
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
            case _ where mode == .intro:
                "Intro · \((intro.title.isEmpty ? logoName : intro.title).replacingOccurrences(of: "/", with: "-")).\(ext)"
            default: "Cargo · \(settings.lightName).\(ext)"
            }
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let closingURL: URL? = if case .image(let url) = intro.icon { url } else { nil }
        guard url.standardizedFileURL != closingURL?.standardizedFileURL,
            url.standardizedFileURL != logo.standardizedFileURL,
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
