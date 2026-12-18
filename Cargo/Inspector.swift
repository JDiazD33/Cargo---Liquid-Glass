import SwiftUI

struct Inspector: View {
    enum Tab: String, CaseIterable {
        case profiles = "Perfiles"
        case design = "Diseño"
        case waves = "Ondas"
        case audio = "Audio"
    }
    @ObservedObject var studio: Studio
    @State private var tab = Tab.profiles
    @State private var workshop = false
    @State private var clip = false
    @State private var confirmReset = false

    var body: some View {
        VStack(spacing: 0) {
            Picker("Panel", selection: $tab) {
                ForEach(Tab.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented).labelsHidden().controlSize(.regular).padding(.horizontal, 14).padding(
                .vertical, 15)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: tab == .design ? 13 : 16) {
                    if tab != .profiles, studio.renderSettings.reference != nil {
                        Text(
                            tab == .audio
                                ? "Puedes recortar o repetir el video. Cambiar de pista activa la versión Logo."
                                : "Al hacer ajustes pasarás a la versión Logo del perfil."
                        )
                        .font(.callout).foregroundStyle(.secondary).fixedSize(
                            horizontal: false, vertical: true)
                    }
                    switch tab {
                    case .profiles: profiles
                    case .design: design
                    case .waves: waves
                    case .audio: audio
                    }
                }.padding(.horizontal, 20).padding(.vertical, 15)
            }.id(tab).id(studio.profile).scrollBounceBehavior(.basedOnSize)
                .onChange(of: tab) { _, panel in
                    if studio.mode == .intro && (panel == .design || panel == .waves) && !studio.playing {
                        studio.preview(at: studio.logoTime)
                    }
                }
            if tab != .audio {
                Divider()
                Button {
                    tab = .audio
                } label: {
                    HStack(spacing: 10) {
                        trackLabel
                        Image(systemName: "chevron.right").foregroundStyle(.secondary)
                    }.contentShape(Rectangle()).padding(.horizontal, 20).padding(.vertical, 13)
                }.buttonStyle(.plain).help("Generar música o ajustar la duración")
            }
        }
        .confirmationDialog("¿Restablecer el perfil?", isPresented: $confirmReset) {
            Button("Restablecer", role: .destructive) {
                if let profile = studio.profile { studio.apply(profile, reset: true) }
            }
        } message: {
            Text(
                "Se perderán los cambios sin guardar. Tu copia guardada se conservará hasta que vuelvas a guardar."
            )
        }
        .sheet(isPresented: $workshop) { LogoWorkshop(draft: studio.design) { studio.create($0) } }
    }

    private var profiles: some View {
        VStack(alignment: .leading, spacing: 11) {
            if let profile = studio.profile {
                profileHeader(profile)
                switch studio.mode {
                case .original:
                    Text(
                        "Video de referencia con su sonido. Elige Logo para editar las ondas o Intro para animar tu marca."
                    )
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                case .logo:
                    Text(
                        "El logo sigue el ritmo de la pista. Elige Intro para revelar un ícono y un nombre al final."
                    )
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                case .intro: introEditor
                }
                Divider().padding(.vertical, 3)
            }
            HStack {
                heading("Perfiles")
                Spacer()
                if studio.canRestoreEdit {
                    Button("Volver a mi edición") { studio.restore() }
                        .buttonStyle(.borderless).foregroundStyle(accent)
                }
            }
            ForEach(Profile.allCases, id: \.self) { scene in
                let selected = studio.profile == scene
                Button {
                    studio.apply(scene)
                } label: {
                    HStack(spacing: 13) {
                        ZStack {
                            Color.black
                            if let cover = scene.cover, let image = studio.thumbnail(cover) {
                                Image(nsImage: image).resizable().scaledToFill()
                                    .scaleEffect(scene == .youtube ? 3.1 : (scene == .apple ? 1.46 : 1.15))
                            } else {
                                Image(systemName: scene == .youtube ? "play.rectangle.fill" : "music.note")
                                    .font(.system(size: 24)).foregroundStyle(.white)
                            }
                        }
                        .frame(width: 59, height: 59)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        VStack(alignment: .leading, spacing: 5) {
                            Text(scene.rawValue).font(.system(size: 14, weight: .semibold))
                            Text(studio.savedProfiles.contains(scene) ? "Edición guardada" : scene.subtitle)
                                .font(.callout).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(selected ? accent : .white.opacity(0.23))
                            .font(.system(size: 16)).padding(.trailing, 5)
                    }
                    .padding(8)
                    .background(
                        selected ? accent.opacity(0.11) : .white.opacity(0.045),
                        in: RoundedRectangle(cornerRadius: 14)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 14).stroke(selected ? accent : .white.opacity(0.06))
                    )
                    .contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel(scene.rawValue)
                    .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
    }

    private func profileHeader(_ profile: Profile) -> some View {
        let saved = studio.savedProfiles.contains(profile) && !studio.dirty
        return VStack(spacing: 12) {
            HStack(spacing: 12) {
                Menu {
                    ForEach(Profile.allCases, id: \.self) { scene in
                        Button(scene.rawValue) { studio.apply(scene) }
                    }
                } label: {
                    heading(profile.rawValue)
                }.menuStyle(.borderlessButton).fixedSize().help("Cambiar perfil")
                Spacer()
                Button {
                    studio.saveProfile()
                } label: {
                    Label(
                        saved ? "Guardado" : "Guardar perfil", systemImage: saved ? "checkmark" : "bookmark")
                }.buttonStyle(.borderless).foregroundStyle(accent)
                    .keyboardShortcut("s", modifiers: [.command, .shift])
                    .disabled(saved).help("Guardar diseño, intro y audio en este Mac")
                Button {
                    confirmReset = true
                } label: {
                    Image(systemName: "arrow.counterclockwise")
                }.buttonStyle(.borderless).help("Recuperar el perfil inicial")
            }
            Picker("Versión", selection: Binding(get: { studio.mode }, set: studio.select)) {
                ForEach(SceneMode.allCases, id: \.self) { mode in
                    if mode != .original || studio.hasReference { Text(mode.rawValue).tag(mode) }
                }
            }.pickerStyle(.segmented).labelsHidden()
        }
    }

    private var introEditor: some View {
        VStack(alignment: .leading, spacing: 13) {
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
                GridRow {
                    Text("Logo inicial")
                    Menu {
                        Button("Crear o editar logo…") {
                            studio.pause()
                            workshop = true
                        }
                        Button("Abrir imagen…") { studio.choose(audio: false) }
                        Button("Editar diseño…") { tab = .design }
                        Divider()
                        ForEach(Emblem.allCases, id: \.self) { emblem in
                            Button(emblem.rawValue) { studio.load(image: emblem.url) }
                        }
                    } label: {
                        Text(studio.logoName).lineLimit(1).truncationMode(.middle)
                    }
                }
                GridRow {
                    Text("Nombre")
                    TextField(
                        "Nombre de cierre",
                        text: Binding(
                            get: { studio.intro.name },
                            set: {
                                let name = String($0.prefix(40))
                                guard name != studio.intro.name else { return }
                                studio.intro.name = name
                                studio.preview(at: studio.duration)
                            }
                        )
                    ).textFieldStyle(.roundedBorder)
                }
                GridRow {
                    Text("Ícono final")
                    Menu {
                        iconChoice(.logo)
                        iconChoice(.apple)
                        iconChoice(.none)
                        Divider()
                        Menu("Íconos") {
                            ForEach(Mark.allCases, id: \.self) { mark in iconChoice(.mark(mark)) }
                        }
                        Menu("Emblemas") {
                            ForEach(Emblem.allCases, id: \.self) { emblem in iconChoice(.emblem(emblem)) }
                        }
                        Button("Abrir imagen…") { studio.choose(audio: false, closing: true) }
                    } label: {
                        Text(studio.intro.icon.title).lineLimit(1).truncationMode(.middle)
                    }
                }
                GridRow {
                    Text("Canción")
                    Menu {
                        Button("Abrir audio…") { studio.choose(audio: true) }
                        Button("Generar música…") {
                            clip = false
                            tab = .audio
                        }
                        Button("Ajustar duración…") {
                            clip = true
                            tab = .audio
                        }
                        Divider()
                        Button("Recuperar pista del perfil") { studio.useProfileAudio() }
                    } label: {
                        Text(studio.audioName).lineLimit(1).truncationMode(.middle)
                    }
                }
            }.controlSize(.large)
            if studio.duration > 15 {
                Button("Recortar canción · \(stamp(studio.duration))") {
                    clip = true
                    tab = .audio
                }.buttonStyle(.borderless).foregroundStyle(accent)
            }
            if !studio.intro.valid {
                Text("Añade un nombre o elige un ícono.").foregroundStyle(.orange)
            }
            Divider()
            VStack(alignment: .leading, spacing: 9) {
                heading("Secuencia")
                Picker(
                    "Transición",
                    selection: Binding(
                        get: { studio.intro.transition },
                        set: {
                            studio.intro.transition = $0
                            previewTransition()
                        }
                    )
                ) {
                    ForEach(Intro.Transition.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.segmented).labelsHidden()
                HStack {
                    Text("Inicio del cierre")
                    Spacer()
                    Text(stamp(studio.changeTime)).monospacedDigit().foregroundStyle(.secondary)
                }
                Slider(
                    value: Binding(
                        get: { studio.intro.changeAt },
                        set: {
                            studio.intro.changeAt = $0
                            previewTransition()
                        }
                    ), in: 0.25...0.75
                ).controlSize(.small).accessibilityLabel("Inicio del cierre")
                HStack(spacing: 6) {
                    let closing = studio.intro.timing(at: studio.time, duration: studio.duration).y
                    choice("Logo", symbol: "circle.dotted", selected: closing == 0) {
                        studio.preview(at: studio.logoTime)
                    }
                    choice("Transición", symbol: "waveform", selected: closing > 0 && closing < 1) {
                        previewTransition()
                    }
                    choice("Cierre", symbol: "textformat", selected: closing == 1) {
                        studio.preview(at: studio.duration)
                    }
                }
            }
            HStack(spacing: 8) {
                Button {
                    if studio.playing { studio.pause() } else { studio.playFromStart() }
                } label: {
                    Label(
                        studio.playing ? "Pausar" : "Ver intro",
                        systemImage: studio.playing ? "pause.fill" : "play.fill"
                    )
                    .frame(maxWidth: .infinity)
                }
                Button {
                    studio.export("mp4")
                } label: {
                    Label("Exportar MP4", systemImage: "square.and.arrow.up").frame(maxWidth: .infinity)
                }.buttonStyle(.borderedProminent)
            }.controlSize(.large).disabled(!studio.intro.valid)
        }.padding(.vertical, 3)
    }

    private func iconChoice(_ icon: Intro.Icon) -> some View {
        Button {
            studio.intro.icon = icon
            studio.preview(at: studio.duration)
        } label: {
            if studio.intro.icon == icon {
                Label(icon.title, systemImage: "checkmark")
            } else {
                Text(icon.title)
            }
        }
    }

    private func previewTransition() {
        let range = studio.intro.transitionRange(duration: studio.duration)
        studio.preview(at: range.lowerBound + 0.61 * (range.upperBound - range.lowerBound))
    }

    private var design: some View {
        Group {
            VStack(alignment: .leading, spacing: 9) {
                HStack {
                    heading("Logo")
                    Text(studio.logoName).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
                    Spacer()
                    Button {
                        studio.pause()
                        workshop = true
                    } label: {
                        Label("Crear logo", systemImage: "wand.and.stars")
                    }.buttonStyle(.borderless).foregroundStyle(accent)
                }
                HStack(spacing: 7) {
                    ForEach(Emblem.allCases, id: \.self) { emblem in
                        tile(url: emblem.url, title: emblem.rawValue) { studio.load(image: emblem.url) }
                    }
                    if !Emblem.allCases.contains(where: { $0.url == studio.logo }) {
                        tile(url: studio.logo, title: studio.logoName) {
                            if studio.isCreatedLogo {
                                studio.pause()
                                workshop = true
                            } else {
                                studio.choose(audio: false)
                            }
                        }
                    }
                    tile(url: nil, title: "Abrir imagen…") { studio.choose(audio: false) }
                }
                adjustment("Tamaño", $studio.settings.scale, 0.6...1.35, unit: "%")
                adjustment("Rotación", $studio.settings.rotation, -180...180, unit: "°")
            }
            Divider()
            materials
            Divider()
            colors
        }
    }

    private var materials: some View {
        VStack(alignment: .leading, spacing: 9) {
            heading("Acabado")
            Picker(
                "Familia",
                selection: Binding(
                    get: { studio.settings.finish.family },
                    set: { studio.settings.selectFamily($0) }
                )
            ) {
                ForEach(Finish.Family.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented).labelsHidden()
            HStack(spacing: 5) {
                ForEach(studio.settings.finish.family.variants, id: \.self) { style in
                    choice(style.rawValue, selected: studio.settings.finish == style) {
                        studio.settings.finish = style
                    }
                }
            }
            adjustment("Brillo", $studio.settings.brightness, 0.35...1.75, unit: "%")
            adjustment("Dispersión", $studio.settings.dispersion, 0...3, unit: "%")
        }
    }

    private var colors: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack {
                heading("Luz")
                Spacer()
                Text(studio.settings.lightName).foregroundStyle(.secondary)
                ColorPicker("Color personalizado", selection: customLight, supportsOpacity: false)
                    .labelsHidden().help("Elegir otro color")
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 5), count: 6), spacing: 4) {
                ForEach(Palette.allCases, id: \.self) { palette in
                    Button {
                        studio.settings.customLight = nil
                        studio.settings.palette = palette
                    } label: {
                        let selected =
                            studio.settings.customLight == nil && studio.settings.palette == palette
                        Circle().fill(
                            LinearGradient(
                                colors: [
                                    light(palette.colors[2]), light(palette.colors[1]),
                                    light(palette.colors[0]),
                                ],
                                startPoint: .topLeading, endPoint: .bottomTrailing)
                        )
                        .frame(width: 28, height: 28)
                        .overlay(Circle().stroke(.white.opacity(0.16)))
                        .padding(3)
                        .overlay(Circle().stroke(selected ? .white : .clear, lineWidth: 1.6))
                    }.buttonStyle(.plain).help(palette.rawValue).accessibilityLabel(palette.rawValue)
                }
            }
        }
    }

    private func light(_ rgb: SIMD4<Float>) -> Color {
        Color(.sRGBLinear, red: Double(rgb.x), green: Double(rgb.y), blue: Double(rgb.z))
    }

    private var customLight: Binding<Color> {
        Binding(
            get: { light(studio.settings.lights[1]) },
            set: { color in
                let rgb = color.resolve(in: EnvironmentValues())
                studio.settings.customLight = SIMD4<Float>(
                    max(0, min(1, rgb.linearRed)), max(0, min(1, rgb.linearGreen)),
                    max(0, min(1, rgb.linearBlue)),
                    1)
            })
    }

    private var waves: some View {
        Group {
            HStack {
                heading("Movimiento")
                Spacer()
                Button("Restablecer") { studio.settings.resetWaves() }.buttonStyle(.plain).foregroundStyle(
                    accent)
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 7) {
                ForEach(WavePattern.allCases, id: \.self) { pattern in
                    choice(pattern.rawValue, selected: studio.settings.pattern == pattern) {
                        studio.settings.pattern = pattern
                    }
                }
            }
            adjustment("Intensidad", $studio.settings.intensity, 0...2, unit: "%")
            adjustment("Densidad", $studio.settings.density, 0.35...2.5, unit: "%")
            adjustment("Velocidad", $studio.settings.speed, 0.7...2.4)
            adjustment("Amortiguación", $studio.settings.damping, 0.5...4)
            Divider()
            heading("Respuesta al audio")
            ForEach(0..<4, id: \.self) { i in
                adjustment(
                    ["Graves", "Medios bajos", "Medios altos", "Agudos"][i],
                    Binding(get: { studio.settings.bands[i] }, set: { studio.settings.bands[i] = $0 }),
                    0...2, unit: "%")
            }
            Text("Estas bandas cambian el movimiento del logo y conservan el sonido original.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var trackLabel: some View {
        HStack(spacing: 10) {
            Image(systemName: "waveform").font(.system(size: 16, weight: .semibold))
                .foregroundStyle(accent).frame(width: 34, height: 34)
                .background(accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 9))
            VStack(alignment: .leading, spacing: 3) {
                Text(studio.audioName).lineLimit(1).truncationMode(.middle).fontWeight(.medium)
                Text("\(studio.sound?.url.pathExtension.uppercased() ?? "WAV")  ·  \(stamp(studio.duration))")
                    .font(.caption).monospacedDigit().foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
        }
    }

    private var audio: some View {
        Group {
            HStack {
                trackLabel
                Menu("Cambiar") {
                    Button("Abrir audio…") { studio.choose(audio: true) }.keyboardShortcut("o")
                    Button("Recuperar pista del perfil") { studio.useProfileAudio() }
                    Button("Resonancia · Demo") { studio.load(audio: resource("Resonancia", "wav")) }
                }.menuStyle(.borderlessButton).fixedSize()
            }
            Picker("Audio", selection: $clip) {
                Text("Generar música").tag(false)
                Text("Ajustar duración").tag(true)
            }.pickerStyle(.segmented).labelsHidden()
            if clip { trimming } else { composer }
        }
    }

    private var composer: some View {
        Group {
            heading("Estilo musical")
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 7), count: 3), spacing: 8) {
                ForEach(MusicStyle.allCases, id: \.self) { style in
                    choice(style.rawValue, symbol: style.symbol, selected: studio.composition.style == style)
                    {
                        studio.composition.style = style
                    }
                }
            }
            secondsField("Duración", value: $studio.composition.seconds, range: 1...180)
            HStack {
                Text("Tempo")
                Slider(
                    value: Binding(
                        get: { Double(studio.composition.bpm) },
                        set: { studio.composition.bpm = Int($0) }), in: 50...190, step: 1
                )
                .controlSize(.small).accessibilityLabel("Tempo")
                Text("\(studio.composition.bpm) BPM").monospacedDigit().foregroundStyle(.secondary)
            }
            adjustment(
                "Cantidad de notas",
                Binding(
                    get: { Float(studio.composition.density) },
                    set: { studio.composition.density = Double($0) }), 0...1, unit: "%")
            HStack {
                Toggle("Percusión", isOn: $studio.composition.drums).toggleStyle(.switch).controlSize(.small)
                Spacer()
                Text("Variación")
                TextField("Número", value: $studio.composition.seed, format: .number.grouping(.never))
                    .frame(width: 55).multilineTextAlignment(.center).help("Usa un número del 1 al 9999")
            }
            HStack(spacing: 10) {
                Button {
                    studio.generate(variation: false)
                } label: {
                    Text("Generar audio").frame(maxWidth: .infinity)
                }.buttonStyle(.borderedProminent)
                Button {
                    studio.generate(variation: true)
                } label: {
                    Label("Otra variación", systemImage: "dice").frame(maxWidth: .infinity)
                }
            }.controlSize(.large)
            Text(
                "Otra variación elige una melodía nueva. Para repetirla, usa el mismo número y los mismos ajustes."
            )
            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var trimming: some View {
        Group {
            HStack {
                heading("Pista original")
                Spacer()
                Text(stamp(studio.sourceDuration)).monospacedDigit().foregroundStyle(.secondary)
            }
            secondsField("Inicio", value: $studio.start, range: 0...max(0.001, studio.sourceDuration - 0.01))
            secondsField("Duración", value: $studio.seconds, range: 0.1...max(600, studio.sourceDuration))
            HStack {
                ForEach([3, 6, 10, 15, 30, 60], id: \.self) { s in
                    choice("\(s) s", selected: studio.seconds == Double(s)) { studio.seconds = Double(s) }
                }
            }
            if studio.start + studio.seconds > studio.sourceDuration + 0.0001 {
                Label(
                    "Se repetirá el fragmento desde el inicio elegido hasta completar el tiempo.",
                    systemImage: "repeat"
                ).foregroundStyle(accent).fixedSize(horizontal: false, vertical: true)
            }
            Button {
                studio.trim()
            } label: {
                Text("Aplicar duración").frame(maxWidth: .infinity)
            }.buttonStyle(.borderedProminent).controlSize(.large)
            Button("Restaurar pista completa") { studio.trim(reset: true) }.frame(maxWidth: .infinity)
                .buttonStyle(.borderless)
        }
    }

    private func secondsField(_ name: String, value: Binding<Double>, range: ClosedRange<Double>) -> some View
    {
        VStack(spacing: 6) {
            HStack {
                Text(name)
                if name == "Duración" {
                    Text("hasta \(Int(range.upperBound)) s").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                TextField(
                    name, value: value, format: .number.precision(.fractionLength(0...2)).grouping(.never)
                )
                .multilineTextAlignment(.trailing).monospacedDigit().frame(width: 72)
                Text("s").foregroundStyle(.secondary)
                Stepper(name, value: value, in: range, step: 1).labelsHidden()
            }
            Slider(value: value, in: range, step: min(0.1, range.upperBound - range.lowerBound))
                .controlSize(.small).accessibilityLabel(name)
        }
    }

    private func choice(_ title: String, symbol: String? = nil, selected: Bool, action: @escaping () -> Void)
        -> some View
    {
        Button(action: action) {
            VStack(spacing: 6) {
                if let symbol { Image(systemName: symbol).font(.system(size: 18)) }
                Text(title).font(.system(size: 12, weight: .medium)).lineLimit(1).minimumScaleFactor(0.78)
            }
            .foregroundStyle(selected ? accent : .white.opacity(0.81))
            .frame(maxWidth: .infinity).frame(height: symbol == nil ? 30 : 61)
            .background(
                selected ? accent.opacity(0.15) : .white.opacity(0.053), in: RoundedRectangle(cornerRadius: 8)
            )
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(selected ? accent.opacity(0.85) : .clear))
            .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(title).accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func heading(_ title: String) -> some View {
        Text(title).font(.system(size: 15, weight: .semibold))
    }

    private func tile(url: URL?, title: String, action: @escaping () -> Void) -> some View {
        let selected = studio.logo == url
        return Button(action: action) {
            ZStack {
                RoundedRectangle(cornerRadius: 11).fill(
                    selected ? accent.opacity(0.13) : .white.opacity(0.05))
                if let url, let image = studio.thumbnail(url) {
                    Image(nsImage: image).renderingMode(.template).resizable().scaledToFit().frame(
                        width: 34, height: 34)
                } else {
                    Image(systemName: "plus").font(.system(size: 17))
                }
            }
            .frame(maxWidth: .infinity).frame(height: 46)
            .overlay(
                RoundedRectangle(cornerRadius: 11).stroke(
                    selected ? accent : .white.opacity(0.09), lineWidth: 1.3)
            )
        }.buttonStyle(.plain).help(title).accessibilityLabel(title)
    }

    private func adjustment(
        _ title: String, _ value: Binding<Float>, _ range: ClosedRange<Float>, unit: String = ""
    ) -> some View {
        VStack(spacing: 4) {
            HStack {
                Text(title)
                Spacer()
                Text(
                    unit.isEmpty
                        ? String(format: "%.2f", value.wrappedValue)
                        : "\(Int((value.wrappedValue*(unit == "%" ? 100:1)).rounded()))\(unit)"
                )
                .monospacedDigit().foregroundStyle(.secondary)
            }
            Slider(value: value, in: range).controlSize(.small).accessibilityLabel(title)
        }
    }
}
