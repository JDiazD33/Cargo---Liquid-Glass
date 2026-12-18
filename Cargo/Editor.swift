import SwiftUI
import UniformTypeIdentifiers

let accent = Color(red: 0.32, green: 0.65, blue: 1)
private let panel = Color(red: 0.105, green: 0.109, blue: 0.132)
private let canvas = Color(red: 0.051, green: 0.055, blue: 0.071)

func stamp(_ seconds: Double) -> String {
    let cs = Int(seconds * 100)
    return String(format: "%02d:%02d.%02d", cs / 6000, (cs / 100) % 60, cs % 100)
}

struct Editor: View {
    @StateObject private var studio = Studio()
    @State private var dragging = false
    @State private var previousLook: Settings?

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
                Inspector(studio: studio).frame(width: 344)
            }
        }
        .disabled(studio.busy)
        .frame(minWidth: 900, minHeight: 650)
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
        .alert(
            "Cargo",
            isPresented: Binding(get: { studio.error != nil }, set: { if !$0 { studio.error = nil } })
        ) {
            Button("Aceptar") { studio.error = nil }
        } message: {
            Text(studio.error ?? "")
        }
        .onAppear {
            NSApp.activate(ignoringOtherApps: true)
            if studio.renderer == nil { studio.apply(Profile.apple.video == nil ? .cargo : .apple) }
        }
        .onChange(of: studio.profile) { _, profile in
            if profile != nil { previousLook = nil }
        }
        .onDisappear {
            studio.pause()
            studio.cancel()
        }
    }

    private var toolbar: some View {
        HStack(spacing: 16) {
            Text("Cargo").font(.system(size: 19, weight: .bold, design: .rounded))
            Button {
                previousLook = studio.settings
                studio.settings.finish = Finish.allCases.filter { $0 != studio.settings.finish }
                    .randomElement()!
                studio.settings.palette = Palette.allCases.filter { $0 != studio.settings.palette }
                    .randomElement()!
                studio.settings.customLight = nil
                studio.settings.pattern = WavePattern.allCases.randomElement()!
            } label: {
                Label("Combinar", systemImage: "shuffle")
            }.buttonStyle(.borderless).help("Combinar otro acabado, paleta y patrón de ondas")
            if let previousLook {
                Button {
                    studio.settings = previousLook
                    self.previousLook = nil
                } label: {
                    Image(systemName: "arrow.uturn.backward")
                }
                .buttonStyle(.borderless).help("Deshacer combinación")
            }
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
                Button(studio.mode == .intro ? "Intro MP4 con audio" : "Video MP4 con audio") {
                    studio.export("mp4")
                }.keyboardShortcut("e")
                Button(studio.mode == .intro ? "Intro ProRes 422 con audio" : "Video ProRes 422 con audio") {
                    studio.export("mov")
                }
                Button("Fotograma PNG") { studio.export("png") }.keyboardShortcut("s")
                Divider()
                Button("Audio WAV") { studio.export("wav") }
                if studio.isCreatedLogo || Emblem.allCases.contains(where: { $0.url == studio.logo }) {
                    Button("Logo transparente PNG") { studio.export("mask") }
                }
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
                Preview(gpu: gpu, time: studio.time, settings: studio.renderSettings) { studio.error = $0 }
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
                let range = studio.intro.transitionRange(duration: sound.duration)
                let normalized = (range.lowerBound / sound.duration)...(range.upperBound / sound.duration)
                Waveform(
                    peaks: sound.peaks, fraction: studio.time / sound.duration,
                    transition: studio.mode == .intro ? normalized : nil
                ) {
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
                        Text(studio.saving ? "Guardando el perfil…" : "Preparando la escena…")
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
