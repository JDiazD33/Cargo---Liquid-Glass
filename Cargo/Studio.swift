import AVFoundation
import SwiftUI
import UniformTypeIdentifiers

@MainActor final class Studio: ObservableObject {
    @Published var settings = Settings()
    @Published private(set) var sound: Sound?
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
    private var loadTask: Task<(Sound, EmblemField, Renderer), Error>?
    var busy: Bool { loading || progress != nil }
    var duration: Double { sound?.duration ?? 0 }
    var audioName: String { sound?.url.deletingPathExtension().lastPathComponent ?? "Resonancia" }

    func load(audio: URL? = nil, image: URL? = nil) {
        guard !busy else { return }
        pause()
        loading = true
        let previous = sound
        let previousField = field
        let nextLogo = image ?? logo
        let task = Task.detached(priority: .userInitiated) {
            let track = try audio.map(Sound.init) ?? previous ?? Sound(url: resource("Resonancia", "wav"))
            let shape = try image.map(EmblemField.init) ?? previousField ?? EmblemField(url: nextLogo)
            return (track, shape, try Renderer(sound: track, emblem: shape))
        }
        loadTask = task
        Task {
            defer {
                loading = false
                loadTask = nil
            }
            do {
                let (track, shape, gpu) = try await task.value
                if audio != nil || previous == nil {
                    let next = try AVAudioPlayer(contentsOf: track.url)
                    next.prepareToPlay()
                    player = next
                    poster = true
                    time = track.posterTime
                }
                sound = track
                field = shape
                if image != nil {
                    thumbnails = thumbnails.filter { item in Emblem.allCases.contains { $0.url == item.key } }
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
        guard let sound, let field, !busy else { return }
        pause()
        let panel = NSSavePanel()
        panel.allowedContentTypes = [ext == "png" ? .png : (ext == "mov" ? .quickTimeMovie : .mpeg4Movie)]
        panel.nameFieldStringValue = "Cargo · \(settings.lightName).\(ext)"
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard url.standardizedFileURL != logo.standardizedFileURL else {
            error = "Elige un destino diferente al archivo del logo."
            return
        }
        let job = Export(sound: sound, emblem: field, settings: settings, size: size, fps: fps)
        let position = time
        progress = 0
        saved = nil
        let operation = Task.detached(priority: .userInitiated) { [weak self] in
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
