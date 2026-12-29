import AVFoundation
import SwiftUI

/// Controles del modo Video. Cada uno puede fijarse en la barra superior.
enum CameraControl: String, CaseIterable, Identifiable {
    case flash, exposure, action, dualCapture, format

    var id: String { rawValue }
    var title: String {
        switch self {
        case .flash: "FLASH"
        case .exposure: "EXPOSICIÓN"
        case .action: "ACCIÓN"
        case .dualCapture: "CAPTURA DUAL"
        case .format: "FORMATO"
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

    static func moving(_ control: CameraControl, by offset: Int, in stored: String) -> String {
        let items = decode(stored)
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
                .overlay { if !model.configuration.action { Capsule().frame(width: 2, height: 30).rotationEffect(.degrees(-45)) } }
                .foregroundStyle(model.configuration.action ? CameraTheme.accent : .white)
                .opacity(model.isAvailable { $0.action = true } ? 1 : 0.4)
        case .dualCapture:
            Image(systemName: "pip").opacity(0.4)
        case .format:
            VStack(spacing: -2) {
                Text(model.configuration.resolution == .hd1080 ? "HD" : model.configuration.resolution == .uhd4K ? "4K" : "720")
                    .font(.system(size: 16, weight: .medium))
                Text("\(model.configuration.fps)").font(.system(size: 12, weight: .medium))
            }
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

/// Panel de seis puntos: cuadrícula de controles; en modo edición fija o quita accesos de la barra superior.
struct ControlsPanel: View {
    let model: CameraModel
    let isEditing: Bool
    @Binding var topBar: String
    let select: (CameraControl) -> Void

    var body: some View {
        let panel = CameraTheme.panel
        ZStack {
            Capsule().fill(.white.opacity(0.5)).frame(width: 38, height: 4)
                .position(x: panel.width / 2, y: 12)
            ForEach(Array(CameraControl.allCases.enumerated()), id: \.element) { index, control in
                let row = CGFloat(index / 3)
                Button { isEditing ? pin(control) : select(control) } label: {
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
                .position(x: CameraTheme.columns[index % 3] - panel.minX, y: 635 - panel.minY + 19 + row * 124)
                .accessibilityLabel(control.title)
            }
        }
        .modifier(PanelBackground(rect: panel))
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
                Option(title: value == .hd1080 ? "HD" : value == .uhd4K ? "4K" : "720",
                       selected: model.configuration.resolution == value,
                       available: model.isAvailable { $0.resolution = value; $0.fps = 30; $0.action = false }) {
                    model.update { $0.resolution = value }
                }
            })
            row("CUADROS", y: 127, options: CameraConfiguration.frameRates.map { fps in
                Option(title: "\(fps)", selected: model.configuration.fps == fps,
                       available: model.isAvailable { $0.fps = fps }) {
                    model.update { $0.fps = fps }
                }
            })
            row("CÓDEC", y: 171, options: [(CameraConfiguration.Codec.h264, "H.264"), (.hevc, "HEVC")].map { codec, title in
                Option(title: title, selected: model.configuration.codec == codec,
                       available: codec == .hevc || !model.configuration.hdr) {
                    model.update { $0.codec = codec }
                }
            })
            row("HDR", y: 215, options: [false, true].map { hdr in
                Option(title: hdr ? "SÍ" : "NO", selected: model.configuration.hdr == hdr,
                       available: model.isAvailable { $0.hdr = hdr }) {
                    model.update { $0.hdr = hdr; if !hdr { $0.codec = .h264 } }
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
                        model.notice = "\(option.title) no está disponible con \(model.configuration.fps) fps en este iPhone."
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
