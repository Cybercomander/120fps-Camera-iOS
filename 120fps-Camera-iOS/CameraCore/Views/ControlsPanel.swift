import AVFoundation
import SwiftUI

/// Controles de la cámara. Cada uno puede fijarse en la barra superior.
enum CameraControl: String, CaseIterable, Identifiable {
    case flash, exposure, action, dualCapture, format, aperture

    var id: String { rawValue }
    var title: String {
        switch self {
        case .flash: "FLASH"
        case .exposure: "EXPOSICIÓN"
        case .action: "ACCIÓN"
        case .dualCapture: "CAPTURA DUAL"
        case .format: "FORMATO"
        case .aperture: "APERTURA"
        }
    }

    /// Controles que sirven en cada modo; los demás no se muestran.
    static func controls(for mode: CaptureMode, isFront: Bool, isPortrait: Bool) -> [CameraControl] {
        switch mode {
        case .cine: [.flash, .exposure, .format, .aperture]
        case .video: [.flash, .exposure, .action, .dualCapture, .format]
        case .photo: [.flash, .exposure]
        }
    }

    /// Orden guardado de la barra superior.
    static let defaultTopBar = "flash,action,dualCapture,format"
    static func decode(_ stored: String) -> [CameraControl] {
        stored.split(separator: ",").compactMap { CameraControl(rawValue: String($0)) }
    }
    static func encode(_ controls: [CameraControl]) -> String { controls.map(\.rawValue).joined(separator: ",") }

    /// Pone un control en el lugar de otro.
    static func moving(_ control: CameraControl, to target: CameraControl, in stored: String) -> String {
        var items = decode(stored)
        guard let from = items.firstIndex(of: control), let to = items.firstIndex(of: target) else { return stored }
        items.insert(items.remove(at: from), at: to)
        return encode(items)
    }

    /// Mueve un lugar entre los controles visibles: los de otros modos no cuentan.
    static func moving(_ control: CameraControl, by offset: Int, in stored: String, visible: [CameraControl] = allCases) -> String {
        let items = decode(stored).filter(visible.contains)
        guard let index = items.firstIndex(of: control), items.indices.contains(index + offset) else { return stored }
        return moving(control, to: items[index + offset], in: stored)
    }
}

/// Ícono de un control según el estado de la cámara.
struct ControlIcon: View {
    let control: CameraControl
    let model: CameraModel

    var body: some View {
        switch control {
        case .flash:
            Image(systemName: model.torch == .on ? "bolt.fill" : model.torch == .auto ? "bolt.badge.a.fill" : "bolt.slash")
                .foregroundStyle(model.torch == .off ? .white : CameraTheme.accent)
        case .exposure:
            Image(systemName: "plusminus")
                .foregroundStyle(model.exposureBias == 0 ? .white : CameraTheme.accent)
        case .action:
            Image(systemName: "figure.run")
                .overlay { if !model.configuration.effective.action { Capsule().frame(width: 2, height: 30).rotationEffect(.degrees(-45)) } }
                .foregroundStyle(model.configuration.effective.action ? CameraTheme.accent : .white)
                .opacity(!model.configuration.isDual && model.isAvailable { $0.action = true } ? 1 : 0.4)
        case .dualCapture:
            Image(systemName: "pip")
                .foregroundStyle(model.configuration.isDual ? CameraTheme.accent : .white)
                .opacity(model.isDualAvailable ? 1 : 0.4)
        case .format:
            VStack(spacing: -2) {
                Text(model.configuration.effective.resolution.shortTitle)
                    .font(.system(size: 16, weight: .medium))
                Text("\(model.configuration.effective.fps)").font(.system(size: 12, weight: .medium))
            }
        case .aperture:
            Image(systemName: "f.cursive")
        }
    }
}

/// Fondo de vidrio común de los paneles inferiores.
private struct PanelBackground: ViewModifier {
    let rect: CGRect
    func body(content: Content) -> some View {
        content
            .frame(width: rect.width, height: rect.height)
            .contentShape(.rect)
            .glassEffect(.regular, in: .rect(cornerRadius: CameraTheme.panelRadius))
            .position(x: rect.midX, y: rect.midY)
    }
}

/// Panel de seis puntos: cuadrícula con los controles del modo; en edición fija o quita accesos de la barra superior.
struct ControlsPanel: View {
    let model: CameraModel
    let isEditing: Bool
    @Binding var topBar: String
    let select: (CameraControl) -> Void
    let close: () -> Void

    var body: some View {
        ScrollView {
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(115), spacing: 0), count: 3), spacing: 30) {
                ForEach(model.controls) { control in
                    Button { isEditing ? pin(control) : select(control) } label: { label(control) }
                        .accessibilityLabel(control.title)
                }
            }
            .padding(.top, 12).padding(.bottom, 30)
        }
        .padding(.top, 44)
        // La barrita cierra el panel; el resto se desplaza.
        .overlay(alignment: .top) {
            Button(action: close) {
                Capsule().fill(.white.opacity(0.5)).frame(width: 38, height: 4)
                    .frame(maxWidth: .infinity, minHeight: 44).contentShape(.rect)
            }
            .accessibilityLabel("Cerrar")
            .simultaneousGesture(DragGesture().onEnded { if $0.translation.height > 40 { close() } })
        }
        .clipShape(.rect(cornerRadius: CameraTheme.panelRadius))
        .modifier(PanelBackground(rect: CameraTheme.panel))
    }

    private func label(_ control: CameraControl) -> some View {
        VStack(spacing: 10) {
            ControlIcon(control: control, model: model)
                .font(.system(size: 26))
                .frame(width: 68, height: 68)
                .background(.black.opacity(0.35), in: .circle)
                .overlay(alignment: .topTrailing) {
                    if isEditing {
                        Image(systemName: CameraControl.decode(topBar).contains(control) ? "minus.circle.fill" : "plus.circle.fill")
                            .font(.system(size: 20))
                    }
                }
            Text(control.title).font(.system(size: 13)).tracking(0.8).lineLimit(1).fixedSize()
        }
    }

    private func pin(_ control: CameraControl) {
        var items = CameraControl.decode(topBar)
        if let index = items.firstIndex(of: control) { items.remove(at: index) } else { items.append(control) }
        topBar = CameraControl.encode(items)
    }
}

/// Selector de formato: resolución, cuadros por segundo, códec y HDR.
struct FormatPanel: View {
    let model: CameraModel
    let close: () -> Void

    var body: some View {
        let rect = CGRect(x: 8, y: 594, width: 386, height: 270)
        ZStack {
            Text("FORMATO").font(.system(size: 16)).tracking(1.5).position(x: rect.width / 2, y: 28)
            Button(action: close) {
                Image(systemName: "xmark").font(.system(size: 17, weight: .medium))
                    .frame(width: 36, height: 36).background(.black.opacity(0.35), in: .circle)
            }
            .position(x: 43, y: 42)
            .accessibilityLabel("Cerrar")

            row("RESOLUCIÓN", y: 83, options: CameraConfiguration.Resolution.allCases.map { value in
                Option(title: value.shortTitle,
                       selected: model.configuration.effective.resolution == value,
                       available: model.isAvailable(value)) {
                    model.update { $0.setResolution(value) }
                }
            })
            row("CUADROS", y: 127, options: CameraConfiguration.frameRates.map { fps in
                Option(title: "\(fps)", selected: model.configuration.effective.fps == fps,
                       available: model.configuration.isDual ? fps == 60 : model.isAvailable { $0.setFPS(fps) }) {
                    model.setFrameRate(fps)
                }
            })
            row("CÓDEC", y: 171, options: [(CameraConfiguration.Codec.h264, "H.264"), (.hevc, "HEVC")].map { codec, title in
                Option(title: title, selected: model.configuration.effective.codec == codec,
                       available: codec == .hevc || !model.configuration.effective.hdr) {
                    model.update { $0.codec = codec }
                }
            })
            row("HDR", y: 215, options: [false, true].map { hdr in
                Option(title: hdr ? "SÍ" : "NO", selected: model.configuration.effective.hdr == hdr,
                       available: model.configuration.isDual ? !hdr : model.isAvailable { $0.setHDR(hdr) }) {
                    model.update { $0.setHDR(hdr) }
                }
            })
        }
        .modifier(PanelBackground(rect: rect))
    }

    private struct Option: Identifiable {
        let title: String
        let selected: Bool
        let available: Bool
        let action: () -> Void
        var id: String { title }
    }

    /// Una opción no disponible se ve atenuada y explica el motivo al tocarla.
    private func row(_ title: String, y: CGFloat, options: [Option]) -> some View {
        HStack(spacing: 0) {
            Text(title).font(.system(size: 13)).tracking(0.8).frame(width: 112, alignment: .leading)
            ForEach(options) { option in
                Button {
                    if option.available {
                        option.action()
                    } else {
                        model.notice = model.configuration.isDual ? "Captura dual graba en 1080p a 60 fps, sin HDR."
                            : model.isCine ? "CINE graba en HD o 4K, hasta 30 fps."
                            : "\(option.title) no está disponible con \(model.configuration.fps) fps en este iPhone."
                    }
                } label: {
                    HStack(spacing: 3) {
                        if option.selected { Circle().frame(width: 6, height: 6) }
                        Text(option.title).font(.system(size: 16, weight: .medium))
                    }
                    .foregroundStyle(option.selected ? CameraTheme.accent : .white)
                    .opacity(option.available ? 1 : 0.35)
                    .frame(minWidth: options.count > 3 ? 48 : 70, minHeight: 44)
                }
                .accessibilityAddTraits(option.selected ? .isSelected : [])
            }
            Spacer(minLength: 0)
        }
        .padding(.leading, 26)
        .frame(width: 386)
        .position(x: 193, y: y)
    }
}

/// Ajuste de compensación de exposición.
struct ExposurePanel: View {
    let model: CameraModel
    let close: () -> Void

    var body: some View {
        let rect = CGRect(x: 8, y: 724, width: 386, height: 140)
        VStack(spacing: 12) {
            HStack {
                Button(action: close) {
                    Image(systemName: "xmark").frame(width: 36, height: 36).background(.black.opacity(0.35), in: .circle)
                }
                .accessibilityLabel("Cerrar")
                Spacer()
                Text("EXPOSICIÓN  \(model.exposureBias, format: .number.precision(.fractionLength(1)))")
                    .font(.system(size: 15)).monospacedDigit()
                Spacer()
                Button("0") { model.setExposureBias(0) }.frame(width: 36, height: 36)
            }
            Slider(value: Binding(get: { model.exposureBias }, set: model.setExposureBias), in: -2...2)
                .tint(CameraTheme.accent)
                .accessibilityLabel("Exposición")
        }
        .padding(.horizontal, 24)
        .modifier(PanelBackground(rect: rect))
    }
}

/// Apertura simulada de CINE: un número menor desenfoca más el fondo.
struct AperturePanel: View {
    private static let stops: [Float] = [2, 2.8, 4, 5.6, 8, 11, 16]

    let model: CameraModel
    let close: () -> Void

    var body: some View {
        let rect = CGRect(x: 8, y: 724, width: 386, height: 140)
        VStack(spacing: 8) {
            HStack {
                Button(action: close) {
                    Image(systemName: "xmark").frame(width: 36, height: 36).background(.black.opacity(0.35), in: .circle)
                }
                .accessibilityLabel("Cerrar")
                Spacer()
                Text("APERTURA").font(.system(size: 15)).tracking(0.8)
                Spacer()
                Color.clear.frame(width: 36, height: 36)
            }
            HStack(spacing: 0) {
                ForEach(Self.stops, id: \.self) { stop in
                    let selected = model.configuration.aperture == stop
                    Button { model.setAperture(stop) } label: {
                        Text(stop, format: .number.precision(.fractionLength(0...1)))
                            .font(.system(size: 16, weight: .medium)).monospacedDigit()
                            .foregroundStyle(selected ? CameraTheme.accent : .white)
                            .frame(maxWidth: .infinity, minHeight: 44).contentShape(.rect)
                    }
                    .accessibilityLabel("f \(stop.formatted())")
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
        }
        .padding(.horizontal, 24)
        .modifier(PanelBackground(rect: rect))
    }
}
