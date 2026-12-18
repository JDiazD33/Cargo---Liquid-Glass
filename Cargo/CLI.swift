import Foundation

enum CLI {
    static let usage = """
        Cargo render salida.mp4|mov|png|wav [opciones]
          --profile nombre      \(Profile.allCases.map(\.rawValue).joined(separator:", "))
          --mode editable       Usar las ondas de Cargo con la pista del perfil
          --mode intro          Animar el logo y revelar el ícono con el nombre
          --name texto          Nombre de cierre de hasta 40 caracteres
          --end-icon nombre     Mismo logo, Apple, Solo nombre, emblema o ícono
          --end-logo logo.png   Imagen de cierre en lugar de --end-icon
          --sequence nombre     Ondas, Barrido o Destello
          --change 0.5          Inicio de la transición, de 0.25 a 0.75 de la duración
          --audio pista.wav     Por defecto, Resonancia
          --compose estilo      \(MusicStyle.allCases.map(\.rawValue).joined(separator:", "))
          --seed 42 --bpm 104   Variación 1–9999 y tempo 50–190
          --notes 0.65          Cantidad de notas 0–1
          --drums on|off        Percusión
          --logo logo.png       Por defecto, Cargo
          --icon nombre         \(Mark.allCases.map(\.rawValue).joined(separator:", "))
          --text iniciales      Hasta 8 caracteres
          --finish nombre       \(Finish.allCases.map(\.rawValue).joined(separator:", "))
          --palette nombre      \(Palette.allCases.map(\.rawValue).joined(separator:", "))
          --pattern nombre      \(WavePattern.allCases.map(\.rawValue).joined(separator:", "))
          --rotation 0          De -180 a 180 grados
          --brightness 1        De 0.35 a 1.75
          --dispersion 1        De 0 a 3
          --density 1           De 0.35 a 2.5
          --size 1080 --fps 60
          --time 0.5            Segundo del PNG
          --duration 4          Segundos de audio y video. Al componer, 1–180
          --start 0             Inicio de la pista. Si hace falta, se repite el fragmento
          --intensity 1         De 0 a 2
          --speed 1.32          De 0.7 a 2.4
          --scale 1             De 0.6 a 1.35
          --damping 1.7         De 0.5 a 4
        """

    static func run(_ args: [String]) async throws {
        if args.first == "--help" {
            print(usage)
            return
        }
        guard args.first == "render", args.count.isMultiple(of: 2) else { throw CargoError.message(usage) }
        let start = ProcessInfo.processInfo.systemUptime
        let url = URL(fileURLWithPath: args[1])
        let keys = stride(from: 2, to: args.count, by: 2)
        var profile: Profile?
        for i in keys where args[i] == "--profile" {
            guard profile == nil,
                let scene = Profile.allCases.first(where: {
                    $0.rawValue.compare(args[i + 1], options: [.caseInsensitive, .diacriticInsensitive])
                        == .orderedSame
                })
            else { throw CargoError.message("Perfil no válido.\n\(usage)") }
            profile = scene
        }
        var audio: URL?
        var logo: URL?
        var composition = profile?.score ?? Composition(seed: .random(in: 1...9999))
        var compose = false
        var artwork: LogoDesign?
        var offset: Double = 0
        var settings = profile?.settings ?? Settings()
        var intro = (profile ?? .cargo).intro
        let isIntro = keys.contains { args[$0] == "--mode" && args[$0 + 1] == "intro" }
        var endImage: URL?
        var hasIcon = false
        let reference = keys.allSatisfy {
            ["--profile", "--size", "--fps", "--time", "--start", "--duration"].contains(args[$0])
        }
        var size = 1080
        var fps = 60
        var time: Double?
        var duration: Double?
        for i in keys {
            let key = args[i]
            let value = args[i + 1]
            let invalid = CargoError.message("Valor no válido para \(key)\n\(usage)")
            func number(_ allowed: ClosedRange<Float>) throws -> Float {
                guard let n = Float(value), allowed.contains(n) else { throw invalid }
                return n
            }
            func option<T: RawRepresentable & CaseIterable>(_ type: T.Type) throws -> T
            where T.RawValue == String {
                guard
                    let answer = T.allCases.first(where: {
                        $0.rawValue.compare(value, options: [.caseInsensitive, .diacriticInsensitive])
                            == .orderedSame
                    })
                else { throw invalid }
                return answer
            }
            switch key {
            case "--profile": break
            case "--mode":
                guard value == "intro" || (!isIntro && profile != nil && value == "editable") else {
                    throw invalid
                }
            case "--name":
                guard isIntro, value.count <= 40 else { throw invalid }
                intro.name = value
            case "--end-logo":
                guard isIntro, !hasIcon else { throw invalid }
                hasIcon = true
                let image = URL(fileURLWithPath: value)
                endImage = image
                intro.icon = .image(image)
            case "--end-icon":
                guard isIntro, !hasIcon else { throw invalid }
                hasIcon = true
                switch value.lowercased() {
                case "mismo logo": intro.icon = .logo
                case "apple": intro.icon = .apple
                case "solo nombre": intro.icon = .none
                default:
                    if let emblem = try? option(Emblem.self) {
                        intro.icon = .emblem(emblem)
                    } else {
                        intro.icon = .mark(try option(Mark.self))
                    }
                }
            case "--sequence":
                guard isIntro else { throw invalid }
                intro.transition = try option(Intro.Transition.self)
            case "--change":
                guard isIntro else { throw invalid }
                intro.changeAt = Double(try number(0.25...0.75))
            case "--audio": audio = URL(fileURLWithPath: value)
            case "--logo": logo = URL(fileURLWithPath: value)
            case "--compose":
                composition.style = try option(MusicStyle.self)
                compose = true
            case "--seed":
                guard let n = Int(value), (1...9999).contains(n) else { throw invalid }
                composition.seed = n
            case "--bpm":
                guard let n = Int(value), (50...190).contains(n) else { throw invalid }
                composition.bpm = n
            case "--notes": composition.density = Double(try number(0...1))
            case "--drums":
                guard ["on", "off"].contains(value) else { throw invalid }
                composition.drums = value == "on"
            case "--icon":
                guard artwork == nil else { throw invalid }
                artwork = LogoDesign(mark: try option(Mark.self))
            case "--text":
                guard !value.isEmpty, value.count <= 8, artwork == nil else { throw invalid }
                artwork = LogoDesign(mode: .text, text: value)
            case "--start":
                guard let n = Double(value), n.isFinite, n >= 0 else { throw invalid }
                offset = n
            case "--finish":
                let finish = try option(Finish.self)
                if !keys.contains(where: { args[$0] == "--palette" }) { settings.selectFamily(finish.family) }
                settings.finish = finish
            case "--pattern": settings.pattern = try option(WavePattern.self)
            case "--rotation": settings.rotation = try number(-180...180)
            case "--brightness": settings.brightness = try number(0.35...1.75)
            case "--dispersion": settings.dispersion = try number(0...3)
            case "--density": settings.density = try number(0.35...2.5)
            case "--size":
                guard let n = Int(value) else { throw invalid }
                size = n
            case "--fps":
                guard let n = Int(value) else { throw invalid }
                fps = n
            case "--time":
                guard let n = Double(value) else { throw invalid }
                time = n
            case "--duration":
                guard let n = Double(value) else { throw invalid }
                duration = n
            case "--palette": settings.palette = try option(Palette.self)
            case "--intensity": settings.intensity = try number(0...2)
            case "--speed": settings.speed = try number(0.7...2.4)
            case "--scale": settings.scale = try number(0.6...1.35)
            case "--damping": settings.damping = try number(0.5...4)
            default: throw invalid
            }
        }
        if isIntro {
            guard intro.valid else { throw CargoError.message("Añade un nombre o un ícono de cierre.") }
            settings.intro = intro
        }
        guard !(compose && (audio != nil || offset != 0)), !(artwork != nil && logo != nil) else {
            throw CargoError.message("Elige un solo origen de audio y un solo logo.")
        }
        let input = audio ?? profile?.audio ?? resource("Resonancia", "wav")
        if logo == nil && artwork == nil { artwork = profile?.design }
        let mask = logo ?? profile?.emblem.url ?? Emblem.cargo.url
        guard
            ![input, mask, endImage].contains(where: { $0?.standardizedFileURL == url.standardizedFileURL })
        else {
            throw CargoError.message("El destino coincide con un archivo de entrada.")
        }
        defer { ScratchFile.endSession() }
        let track: Track
        if compose {
            if let duration { composition.seconds = duration }
            track = try composition.makeTrack()
            print("Cargo · \(track.name) · \(composition.bpm) BPM")
        } else {
            let source: Track
            if let profile, audio == nil {
                source = try await profile.makeTrack()
                if reference {
                    settings.reference = source.film
                    settings.referenceStart = offset
                }
            } else {
                source = try Track(url: input)
            }
            if offset > 0 || duration != nil {
                track = try source.segment(
                    start: offset, seconds: duration ?? (source.sound.duration - offset))
            } else {
                track = source
            }
        }
        let sound = track.sound
        defer { withExtendedLifetime(track) {} }
        if url.pathExtension.lowercased() == "wav" {
            try track.saveWAV(to: url)
            print("Cargo · \(sound.duration) s · \(url.path)")
            return
        }
        let generated = try artwork?.makeLogo()
        let field = try withExtendedLifetime(generated) { try EmblemField(url: generated?.url ?? mask) }
        let job = Export(sound: sound, emblem: field, settings: settings, size: size, fps: fps)
        try job.save(to: url, at: time ?? profile?.poster(for: sound) ?? sound.posterTime)
        let elapsed = ProcessInfo.processInfo.systemUptime - start
        print(String(format: "Cargo · %d × %d · %.2f s de proceso · %@", size, size, elapsed, url.path))
    }
}
