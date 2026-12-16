import SwiftUI

struct LogoWorkshop: View {
    @Environment(\.dismiss) private var dismiss
    @State var draft: LogoDesign
    let apply: (LogoDesign) -> Void
    @State private var width: CGFloat = 85
    @State private var drawing = false

    var body: some View {
        VStack(spacing: 20) {
            HStack {
                Text("Crear logo").font(.title2.bold())
                Spacer()
                Picker("Origen", selection: $draft.mode) {
                    ForEach(LogoDesign.Mode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.segmented).labelsHidden().fixedSize()
            }
            HStack(spacing: 24) {
                ZStack {
                    Color.black.opacity(0.72)
                    if let image = draft.mask(size: 512) {
                        Image(decorative: image, scale: 2).resizable().scaledToFit()
                    }
                }
                .frame(width: 256, height: 256)
                .clipShape(RoundedRectangle(cornerRadius: 24))
                .overlay(RoundedRectangle(cornerRadius: 24).stroke(.white.opacity(0.12)))
                .contentShape(Rectangle())
                .gesture(sketch, including: draft.mode == .sketch ? .gesture : .none)
                .accessibilityLabel("Silueta del logo")
                VStack(alignment: .leading, spacing: 16) {
                    switch draft.mode {
                    case .library: library
                    case .shape: generator
                    case .text:
                        Text("Iniciales o palabra").font(.headline)
                        TextField("Escribe hasta 8 caracteres", text: $draft.text)
                            .onChange(of: draft.text) { _, value in draft.text = String(value.prefix(8)) }
                            .textFieldStyle(.roundedBorder).controlSize(.large)
                        Picker("Tipografía", selection: $draft.face) {
                            ForEach(LogoDesign.Lettering.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                        }
                        Text("Las letras cortas y gruesas hacen más visible el movimiento del vidrio.")
                            .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    case .sketch:
                        Text("Trazo libre").font(.headline)
                        Text("Dibuja sobre el recuadro negro. Cambia el grosor antes de cada trazo.")
                            .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        labeled("Grosor", value: $width, range: 18...205)
                        HStack {
                            Button("Deshacer") { draft.strokes.removeLast() }
                            Button("Limpiar") { draft.strokes.removeAll() }
                        }.disabled(draft.strokes.isEmpty)
                    }
                }.frame(width: 292)
            }.frame(height: 272)
            Divider()
            HStack {
                Text(draft.title).foregroundStyle(.secondary).lineLimit(1)
                Spacer()
                Button("Cancelar") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Usar logo") {
                    dismiss()
                    apply(draft)
                }
                .keyboardShortcut(.defaultAction).disabled(!draft.valid)
            }
        }
        .padding(24)
        .preferredColorScheme(.dark)
    }

    private var library: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 6), spacing: 10) {
            ForEach(Mark.allCases, id: \.self) { mark in
                Button {
                    draft.mark = mark
                } label: {
                    if let image = LogoDesign(mark: mark).mask(size: 96) {
                        Image(decorative: image, scale: 2).resizable().scaledToFit()
                            .frame(width: 33, height: 33).frame(maxWidth: .infinity).frame(height: 51)
                            .background(
                                draft.mark == mark ? accent.opacity(0.22) : .white.opacity(0.06),
                                in: RoundedRectangle(cornerRadius: 11)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 11).stroke(draft.mark == mark ? accent : .clear))
                    }
                }.buttonStyle(.plain).help(mark.rawValue).accessibilityLabel(mark.rawValue)
            }
        }
    }

    private var generator: some View {
        Group {
            HStack {
                Text("Forma radial").font(.headline)
                Spacer()
                Button {
                    draft.randomize()
                } label: {
                    Label("Otra forma", systemImage: "dice")
                }
            }
            Stepper("Puntas   \(draft.lobes)", value: $draft.lobes, in: 3...18)
            labeled("Profundidad", value: $draft.depth, range: 0.05...0.75)
            labeled("Giro de las puntas", value: $draft.twist, range: -0.6...0.6)
            labeled("Abertura central", value: $draft.hole, range: 0...0.65)
        }
    }

    private func labeled(_ name: String, value: Binding<CGFloat>, range: ClosedRange<CGFloat>) -> some View {
        VStack(spacing: 4) {
            HStack {
                Text(name)
                Spacer()
                Text("\(Int((value.wrappedValue*(range.upperBound>1 ? 1:100)).rounded()))")
                    .monospacedDigit().foregroundStyle(.secondary)
            }
            Slider(value: value, in: range).controlSize(.small).accessibilityLabel(name)
        }
    }

    private var sketch: some Gesture {
        DragGesture(minimumDistance: 0).onChanged { event in
            let point = CGPoint(
                x: min(1, max(0, event.location.x / 256)) * 1000,
                y: min(1, max(0, event.location.y / 256)) * 1000)
            if !drawing {
                drawing = true
                draft.strokes.append(Stroke(points: [point], width: width))
            }
            if !draft.strokes.isEmpty { draft.strokes[draft.strokes.count - 1].points.append(point) }
        }.onEnded { _ in drawing = false }
    }
}
