import Foundation

struct Export {
    let sound: Sound
    let emblem: EmblemField
    let settings: Settings
    let size: Int
    let fps: Int

    func save(
        to url: URL, at time: Double, duration: Double? = nil,
        progress: @escaping (Double) -> Void = { _ in }
    ) throws {
        guard (64...4096).contains(size), size.isMultiple(of: 2), (1...120).contains(fps),
            time.isFinite, time >= 0, time <= sound.duration
        else {
            throw CargoError.message("Revisa el tamaño, los fps y el tiempo del fotograma.")
        }
        guard url.standardizedFileURL != sound.url.standardizedFileURL else {
            throw CargoError.message("Elige un destino diferente al audio original.")
        }
        let gpu = try Renderer(sound: sound, emblem: emblem)
        let ext = url.pathExtension.lowercased()
        if ext == "png" {
            try gpu.png(to: url, at: time, size: size, settings: settings)
            return
        }
        guard ["mp4", "mov"].contains(ext) else { throw CargoError.message("Usa .mp4, .mov o .png.") }
        let seconds = duration ?? sound.duration
        guard seconds > 0, seconds <= sound.duration else {
            throw CargoError.message("La duración debe estar dentro de la pista de audio.")
        }
        let count = Int64(ceil(seconds * Double(fps) - 1e-9))
        let temp = url.deletingLastPathComponent().appendingPathComponent(".cargo-\(UUID().uuidString).\(ext)")
        let fm = FileManager.default
        defer { try? fm.removeItem(at: temp) }
        var problem: Error?
        let message = cargoWriteMovie(temp, size, Int32(fps), count, ext == "mov", sound.url) { buffer, i in
            do {
                try Task.checkCancellation()
                try gpu.render(buffer, at: Double(i) / Double(fps), settings)
                if i % 6 == 0 { progress(Double(i) / Double(count)) }
                return true
            } catch {
                problem = error
                return false
            }
        }
        if let problem { throw problem }
        if let message { throw CargoError.message(message) }
        try Task.checkCancellation()
        if fm.fileExists(atPath: url.path) {
            _ = try fm.replaceItemAt(url, withItemAt: temp)
        } else {
            try fm.moveItem(at: temp, to: url)
        }
    }
}
