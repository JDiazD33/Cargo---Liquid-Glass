import SwiftUI
import UniformTypeIdentifiers

private let accent = Color(red: 0.32, green: 0.65, blue: 1)
private let panel = Color(red: 0.105, green: 0.109, blue: 0.132)
private let canvas = Color(red: 0.051, green: 0.055, blue: 0.071)

private func stamp(_ seconds: Double) -> String {
    let cs = Int(seconds * 100)
    return String(format: "%02d:%02d.%02d", cs / 6000, (cs / 100) % 60, cs % 100)
}

struct Editor: View {
    @StateObject private var studio = Studio()
    @State private var dragging = false

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Divider()
            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    stage
                    Divider()
                    transport
                }
                .background(canvas)
                Divider()
                Inspector(studio: studio).frame(width: 302)
            }
        }
        .disabled(studio.busy)
        .frame(minWidth: 860, minHeight: 625)
        .background(panel.ignoresSafeArea())
        .ignoresSafeArea(.container, edges: .top)
        .foregroundStyle(.white)
        .tint(accent)
        .preferredColorScheme(.dark)
        .overlay { status }
        .overlay {
            if dragging {
                RoundedRectangle(cornerRadius: 18).stroke(accent, lineWidth: 3).padding(5)
                    .allowsHitTesting(false)
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard !studio.busy, let url = urls.first,
                let type = UTType(filenameExtension: url.pathExtension)
            else { return false }
            if type.conforms(to: .image) {
                studio.load(image: url)
                return true
            }
            if type.conforms(to: .audio) {
                studio.load(audio: url)
                return true
            }
            return false
        } isTargeted: {
            dragging = $0
        }
        .alert("Cargo", isPresented: Binding(get: { studio.error != nil }, set: { if !$0 { studio.error = nil } }))
        {
            Button("Aceptar") { studio.error = nil }
        } message: {
            Text(studio.error ?? "")
        }
        .onAppear {
            NSApp.activate(ignoringOtherApps: true)
            if studio.renderer == nil { studio.load() }
        }
        .onDisappear {
            studio.pause()
            studio.cancel()
        }
    }

    private var toolbar: some View {
        HStack(spacing: 16) {
            Text("Cargo").font(.system(size: 19, weight: .bold, design: .rounded))
            Spacer()
            Menu {
                Picker("Resolución", selection: $studio.size) {
                    ForEach([720, 960, 1080, 1440, 2160], id: \.self) { size in
                        Text("\(String(size)) × \(String(size))").tag(size)
                    }
                }.pickerStyle(.inline)
                Divider()
                Picker("Fotogramas por segundo", selection: $studio.fps) {
                    ForEach([24, 30, 60], id: \.self) { Text("\($0) fps").tag($0) }
                }.pickerStyle(.inline)
            } label: {
                HStack(spacing: 7) {
                    Text("\(String(studio.size)) × \(String(studio.size))  ·  \(studio.fps) fps")
                    Image(systemName: "chevron.down").font(.caption)
                }
                .foregroundStyle(.white.opacity(0.74))
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            Menu {
                Button("Video MP4 con audio") { studio.export("mp4") }.keyboardShortcut("e")
                Button("Video ProRes 422 con audio") { studio.export("mov") }
                Button("Fotograma PNG") { studio.export("png") }.keyboardShortcut("s")
            } label: {
                Label("Exportar", systemImage: "square.and.arrow.up")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white).padding(.horizontal, 16).padding(.vertical, 8)
                    .background(Color(red: 0.1, green: 0.42, blue: 0.96), in: Capsule())
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .disabled(studio.renderer == nil)
        }
        .padding(.leading, 88).padding(.trailing, 18).frame(height: 58)
        .background(WindowDragGestureArea())
    }

    private var stage: some View {
        ZStack {
            canvas
            if let gpu = studio.renderer {
                Preview(gpu: gpu, time: studio.time, settings: studio.settings) { studio.error = $0 }
                    .aspectRatio(1, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 15))
                    .overlay(RoundedRectangle(cornerRadius: 15).stroke(.white.opacity(0.075), lineWidth: 1))
                    .padding(22)
                    .accessibilityLabel("Vista previa de Cargo")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var transport: some View {
        HStack(spacing: 16) {
            Button {
                studio.toggle()
            } label: {
                Image(systemName: studio.playing ? "pause.fill" : "play.fill")
                    .font(.system(size: 16)).offset(x: studio.playing ? 0 : 1)
                    .frame(width: 42, height: 42).foregroundStyle(.black).background(.white, in: Circle())
            }.buttonStyle(.plain).keyboardShortcut(.space, modifiers: [])
                .help(studio.playing ? "Pausar (barra espaciadora)" : "Reproducir (barra espaciadora)")
            Text(stamp(studio.time)).monospacedDigit().font(.system(size: 12))
            if let sound = studio.sound {
                Waveform(peaks: sound.peaks, fraction: studio.time / sound.duration) {
                    studio.seek($0 * sound.duration)
                }.frame(height: 42)
            }
            Text(stamp(studio.duration)).monospacedDigit().font(.system(size: 12))
                .foregroundStyle(.secondary)
            Button {
                studio.loop()
            } label: {
                Image(systemName: "repeat").font(.system(size: 16, weight: .medium))
                    .foregroundStyle(studio.looping ? accent : .secondary)
            }.buttonStyle(.plain).help("Repetir la pista")
        }
        .padding(.horizontal, 22).frame(height: 84).background(panel)
    }

    @ViewBuilder private var status: some View {
        if studio.busy {
            ZStack {
                Color.black.opacity(0.43).ignoresSafeArea()
                VStack(spacing: 16) {
                    if let value = studio.progress {
                        Text("Exportando  \(Int(value*100)) %").monospacedDigit()
                        ProgressView(value: value).frame(width: 210)
                    } else {
                        ProgressView().controlSize(.small)
                        Text("Preparando la escena…")
                    }
                    Button("Cancelar") { studio.cancel() }
                }.padding(24).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
            }
        } else if let url = studio.saved {
            VStack {
                HStack(spacing: 12) {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                    Text("Archivo guardado")
                    Button("Ver en Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([url])
                        studio.saved = nil
                    }
                    Button {
                        studio.saved = nil
                    } label: {
                        Image(systemName: "xmark")
                    }.buttonStyle(.plain)
                }
                .padding(12).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
                .padding(.top, 66)
                Spacer()
            }.task(id: url) {
                try? await Task.sleep(for: .seconds(6))
                if !Task.isCancelled { studio.saved = nil }
            }
        }
    }
}

private struct WindowDragGestureArea: NSViewRepresentable {
    final class DragArea: NSView { override var mouseDownCanMoveWindow: Bool { true } }
    func makeNSView(context: Context) -> NSView { DragArea() }
    func updateNSView(_ view: NSView, context: Context) {}
}

private struct Inspector: View {
    @ObservedObject var studio: Studio

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        heading("Audio")
                        Spacer()
                        Menu {
                            Button("Abrir audio…") { studio.choose(audio: true) }.keyboardShortcut("o")
                            Button("Resonancia · Demo") { studio.load(audio: resource("Resonancia", "wav")) }
                        } label: {
                            Text("Cambiar").foregroundStyle(accent)
                        }
                        .menuStyle(.borderlessButton).fixedSize()
                    }
                    HStack(spacing: 12) {
                        Image(systemName: "waveform").font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(accent).frame(width: 36, height: 36)
                            .background(accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 9))
                        VStack(alignment: .leading, spacing: 3) {
                            Text(studio.audioName).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                            Text(
                                "\(studio.sound?.url.pathExtension.uppercased() ?? "WAV")  ·  \(stamp(studio.duration))"
                            )
                            .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading).padding(10)
                    .background(.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 12))
                }
                Divider()
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        heading("Logo")
                        Spacer()
                        Text(
                            Emblem.allCases.first { $0.url == studio.logo }?.rawValue
                                ?? studio.logo.deletingPathExtension().lastPathComponent
                        )
                        .lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
                    }
                    HStack(spacing: 8) {
                        ForEach(Emblem.allCases, id: \.self) { emblem in
                            tile(url: emblem.url, title: emblem.rawValue) { studio.load(image: emblem.url) }
                        }
                        let custom = !Emblem.allCases.contains(where: { $0.url == studio.logo })
                        tile(url: custom ? studio.logo : nil, title: "Abrir logo…") { studio.choose(audio: false) }
                    }
                    Picker("Acabado", selection: $studio.settings.finish) {
                        ForEach(Finish.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented).labelsHidden()
                    slider("Tamaño", value: $studio.settings.scale, range: 0.6...1.35, percent: true)
                }
                Divider()
                VStack(alignment: .leading, spacing: 13) {
                    HStack {
                        heading("Luz")
                        Spacer()
                        Text(studio.settings.lightName).foregroundStyle(.secondary)
                        ColorPicker("Color personalizado", selection: customLight, supportsOpacity: false)
                            .labelsHidden().help("Elegir otro color")
                    }
                    HStack {
                        ForEach(Palette.allCases, id: \.self) { palette in
                            let rgb = palette.colors[1]
                            let color = Color(
                                .sRGBLinear, red: Double(rgb.x), green: Double(rgb.y), blue: Double(rgb.z))
                            Button {
                                studio.settings.customLight = nil
                                studio.settings.palette = palette
                            } label: {
                                Circle().fill(color.gradient).frame(width: 26, height: 26)
                                    .overlay(Circle().stroke(.white.opacity(0.2)))
                                    .padding(4)
                                    .overlay(
                                        Circle().stroke(
                                            studio.settings.customLight == nil && studio.settings.palette == palette
                                                ? .white : .clear, lineWidth: 1.7))
                            }.buttonStyle(.plain).help(palette.rawValue).accessibilityLabel(palette.rawValue)
                            if palette != .silver { Spacer(minLength: 0) }
                        }
                    }
                }
                Divider()
                VStack(alignment: .leading, spacing: 15) {
                    HStack {
                        heading("Ondas")
                        Spacer()
                        Button("Restablecer") {
                            let defaults = Settings()
                            studio.settings.speed = defaults.speed
                            studio.settings.intensity = defaults.intensity
                            studio.settings.damping = defaults.damping
                        }
                        .buttonStyle(.plain).foregroundStyle(accent)
                    }
                    slider("Intensidad", value: $studio.settings.intensity, range: 0...2, percent: true)
                    slider("Velocidad", value: $studio.settings.speed, range: 0.7...2.4)
                    slider("Amortiguación", value: $studio.settings.damping, range: 0.5...4)
                }
            }
            .padding(22)
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    private var customLight: Binding<Color> {
        Binding(
            get: {
                let tint = studio.settings.lights[1]
                return Color(.sRGBLinear, red: Double(tint.x), green: Double(tint.y), blue: Double(tint.z))
            },
            set: { color in
                let rgb = color.resolve(in: EnvironmentValues())
                studio.settings.customLight = SIMD4<Float>(
                    max(0, min(1, rgb.linearRed)), max(0, min(1, rgb.linearGreen)), max(0, min(1, rgb.linearBlue)),
                    1)
            })
    }

    private func heading(_ text: String) -> some View {
        Text(text).font(.system(size: 15, weight: .semibold))
    }

    private func tile(url: URL?, title: String, action: @escaping () -> Void) -> some View {
        let selected = studio.logo == url
        return Button(action: action) {
            ZStack {
                RoundedRectangle(cornerRadius: 11).fill(selected ? accent.opacity(0.13) : .white.opacity(0.05))
                if let url, let image = studio.thumbnail(url) {
                    Image(nsImage: image).renderingMode(.template).resizable()
                        .scaledToFit().frame(width: 36, height: 36)
                } else {
                    Image(systemName: "plus").font(.system(size: 17))
                }
            }
            .frame(maxWidth: .infinity).frame(height: 46)
            .overlay(
                RoundedRectangle(cornerRadius: 11).stroke(selected ? accent : .white.opacity(0.09), lineWidth: 1.3))
        }.buttonStyle(.plain).help(title).accessibilityLabel(title)
    }

    private func slider(_ title: String, value: Binding<Float>, range: ClosedRange<Float>, percent: Bool = false)
        -> some View
    {
        VStack(spacing: 5) {
            HStack {
                Text(title)
                Spacer()
                Text(
                    percent
                        ? "\(Int((value.wrappedValue*100).rounded())) %"
                        : String(format: "%.2f", value.wrappedValue)
                )
                .monospacedDigit().foregroundStyle(.secondary)
            }
            Slider(value: value, in: range).controlSize(.small).accessibilityLabel(title)
        }
    }
}
