import Foundation

/// Store only the inputs. Recreate the signal, distance field and GPU resources on open.
struct ProfileEdit: Codable {
    enum Logo: Codable {
        case emblem(Emblem)
        case design(LogoDesign)
        case image(URL)
    }

    struct Audio: Codable {
        var url: URL
        let name: String
    }

    let settings: Settings
    let mode: SceneMode
    var intro: Intro
    var logo: Logo
    let composition: Composition
    var audio: Audio?
    let start: Double
    let length: Double?
}

struct ProfileStore {
    let root: URL

    init(root: URL = URL.applicationSupportDirectory.appending(path: "Cargo/Perfiles")) {
        self.root = root
    }

    private func folder(_ profile: Profile) -> URL { root.appending(path: profile.filename) }

    func contains(_ profile: Profile) -> Bool {
        FileManager.default.fileExists(atPath: folder(profile).appending(path: "perfil.json").path)
    }

    func load(_ profile: Profile) throws -> ProfileEdit? {
        guard contains(profile) else { return nil }
        let base = folder(profile)
        let data = try Data(contentsOf: base.appending(path: "perfil.json"))
        var edit = try JSONDecoder().decode(ProfileEdit.self, from: data)
        func source(_ name: URL, in subfolder: String) throws -> URL {
            let url = base.appending(path: subfolder).appendingPathComponent(name.lastPathComponent)
            guard FileManager.default.isReadableFile(atPath: url.path) else {
                throw CargoError.message("Falta el archivo «\(url.lastPathComponent)» del perfil.")
            }
            return url
        }
        if case .image(let url) = edit.logo { edit.logo = .image(try source(url, in: "Logo")) }
        if case .image(let url) = edit.intro.icon { edit.intro.icon = .image(try source(url, in: "Icono")) }
        if let audio = edit.audio { edit.audio?.url = try source(audio.url, in: "Audio") }
        return edit
    }

    // Stage a complete self-contained directory before replacing an earlier version.
    func save(_ value: ProfileEdit, for profile: Profile) throws {
        let fm = FileManager.default
        let staging = root.appending(path: UUID().uuidString)
        defer { try? fm.removeItem(at: staging) }
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        func copy(_ url: URL, into subfolder: String) throws -> URL {
            let directory = staging.appending(path: subfolder)
            try fm.createDirectory(at: directory, withIntermediateDirectories: true)
            try fm.copyItem(at: url, to: directory.appendingPathComponent(url.lastPathComponent))
            return URL(filePath: "/" + url.lastPathComponent)
        }
        var edit = value
        if case .image(let url) = value.logo { edit.logo = .image(try copy(url, into: "Logo")) }
        if case .image(let url) = value.intro.icon { edit.intro.icon = .image(try copy(url, into: "Icono")) }
        if let audio = value.audio { edit.audio?.url = try copy(audio.url, into: "Audio") }
        try JSONEncoder().encode(edit).write(to: staging.appending(path: "perfil.json"))
        try Task.checkCancellation()
        let destination = folder(profile)
        if fm.fileExists(atPath: destination.path) {
            _ = try fm.replaceItemAt(destination, withItemAt: staging)
        } else {
            try fm.moveItem(at: staging, to: destination)
        }
    }
}
