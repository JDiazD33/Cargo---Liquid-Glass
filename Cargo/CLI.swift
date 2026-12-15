import Foundation

enum CLI {
    static let usage = """
        Cargo render salida.mp4|mov|png [opciones]
          --audio pista.wav     Por defecto, Resonancia
          --logo logo.png       Por defecto, Cargo
          --finish nombre       Vidrio (por defecto) o Prisma
          --palette nombre      Cobalto, Cereza, Ámbar, Iris, Jade, Plata
          --size 1080 --fps 60
          --time 0.5            Segundo del PNG
          --duration 4          Recortar el video desde el inicio
          --intensity 1         De 0 a 2
          --speed 1.32          De 0.7 a 2.4
          --scale 1             De 0.6 a 1.35
          --damping 1.7         De 0.5 a 4
        """

    static func run(_ args: [String]) throws {
        if args.first == "--help" {
            print(usage)
            return
        }
        guard args.first == "render", args.count.isMultiple(of: 2) else { throw CargoError.message(usage) }
        let start = ProcessInfo.processInfo.systemUptime
        let url = URL(fileURLWithPath: args[1])
        var audio = resource("Resonancia", "wav")
        var logo = Emblem.cargo.url
        var settings = Settings()
        var size = 1080
        var fps = 60
        var time: Double?
        var duration: Double?
        for i in stride(from: 2, to: args.count, by: 2) {
            let key = args[i]
            let value = args[i + 1]
            let invalid = CargoError.message("Valor no válido para \(key)\n\(usage)")
            func number(_ allowed: ClosedRange<Float>) throws -> Float {
                guard let n = Float(value), allowed.contains(n) else { throw invalid }
                return n
            }
            switch key {
            case "--audio": audio = URL(fileURLWithPath: value)
            case "--logo": logo = URL(fileURLWithPath: value)
            case "--finish":
                guard let finish = Finish.allCases.first(where: {
                    $0.rawValue.caseInsensitiveCompare(value) == .orderedSame
                }) else { throw invalid }
                settings.finish = finish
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
            case "--palette":
                guard
                    let p = Palette.allCases.first(where: {
                        $0.rawValue.compare(value, options: [.caseInsensitive, .diacriticInsensitive])
                            == .orderedSame
                    })
                else { throw invalid }
                settings.palette = p
            case "--intensity": settings.intensity = try number(0...2)
            case "--speed": settings.speed = try number(0.7...2.4)
            case "--scale": settings.scale = try number(0.6...1.35)
            case "--damping": settings.damping = try number(0.5...4)
            default: throw invalid
            }
        }
        guard url.standardizedFileURL != logo.standardizedFileURL else {
            throw CargoError.message("El destino coincide con el logo.")
        }
        let sound = try Sound(url: audio)
        let job = Export(sound: sound, emblem: try EmblemField(url: logo), settings: settings, size: size, fps: fps)
        try job.save(to: url, at: time ?? sound.posterTime, duration: duration)
        let elapsed = ProcessInfo.processInfo.systemUptime - start
        print(String(format: "Cargo · %d × %d · %.2f s de proceso · %@", size, size, elapsed, url.path))
    }
}
