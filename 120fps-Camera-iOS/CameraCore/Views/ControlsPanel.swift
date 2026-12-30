import AVFoundation
import SwiftUI

/// Controles de la cámara. Cada uno puede fijarse en la barra superior.
enum CameraControl: String, CaseIterable, Identifiable {
    case flash, exposure, action, dualCapture, format, aperture
    case kind, portrait, live, aspect, timer, size, macro, framing, settings

    var id: String { rawValue }
    var title: String {
        switch self {
        case .flash: "FLASH"
        case .exposure: "EXPOSICIÓN"
        case .action: "ACCIÓN"
        case .dualCapture: "CAPTURA DUAL"
        case .format: "FORMATO"
        case .aperture: "APERTURA"
        case .kind: "TIPO"
        case .portrait: "RETRATO"
        case .live: "LIVE"
        case .aspect: "RELACIÓN"
        case .timer: "TEMPORIZADOR"
        case .size: "RESOLUCIÓN"
        case .macro: "MACRO"
        case .framing: "ENCUADRE"
        case .settings: "AJUSTES"
        }
    }

    /// Controles que sirven en cada modo; los demás no se muestran.
    static func controls(for mode: CaptureMode, isFront: Bool, isPortrait: Bool) -> [CameraControl] {
        switch mode {
        case .cine: [.flash, .exposure, .format, .aperture, .settings]
        case .video: [.flash, .exposure, .action, .dualCapture, .kind, .format, .settings]
        case .photo: [.flash, .exposure, .portrait] + (isPortrait ? [.aperture] : []) + [.live, .aspect, .timer, .size]
            + (isFront ? (isPortrait ? [] : [.framing]) : [.macro]) + [.settings]
        }
    }

    /// Orden guardado de la barra superior.
    static let defaultTopBar = "flash,action,dualCapture,format,kind,live,portrait,aspect,timer"
    static func decode(_ stored: String) -> [CameraControl] {
        stored.split(separator: ",").compactMap { CameraControl(rawValue: String($0)) }
    }
    /// Controles de la barra: los elegidos por la persona y, al final, los que están encendidos aunque no los haya elegido.
    /// Así siempre se ve por qué la cámara se comporta distinto.
    static func visible(in stored: String, for configuration: CameraConfiguration, from available: [CameraControl]) -> [CameraControl] {
        let chosen = decode(stored).filter(available.contains)
        let active: [(CameraControl, Bool)] = [
            (.kind, configuration.kind != .normal), (.portrait, configuration.portrait), (.live, configuration.live),
            (.aspect, configuration.aspect != .fourThree), (.timer, configuration.timer > 0), (.aperture, configuration.mode == .cine),
        ]
        return chosen + active.filter { $0.1 && available.contains($0.0) && !chosen.contains($0.0) }.map(\.0)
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
                .opacity(!model.configuration.isDual && model.configuration.kind == .normal && model.isAvailable { $0.action = true } ? 1 : 0.4)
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
            .opacity(model.fixedFormat == nil ? 1 : 0.4)
        case .aperture:
            Image(systemName: "f.cursive")
        case .kind:
            Image(systemName: model.configuration.kind.symbol)
                .foregroundStyle(tint(model.configuration.kind != .normal))
        case .portrait:
            Image(systemName: "person.and.background.dotted").foregroundStyle(tint(model.configuration.portrait))
        case .live:
            Image(systemName: model.configuration.live ? "livephoto" : "livephoto.slash").foregroundStyle(tint(model.configuration.live))
        case .aspect:
            Text(model.configuration.aspect.rawValue).font(.system(size: 15, weight: .semibold))
                .foregroundStyle(tint(model.configuration.aspect != .fourThree))
        case .timer:
            HStack(spacing: 2) {
                Image(systemName: "timer")
                if model.configuration.timer > 0 { Text("\(model.configuration.timer)").font(.system(size: 13, weight: .semibold)) }
            }
            .foregroundStyle(tint(model.configuration.timer > 0))
        case .size:
            VStack(spacing: -2) {
                Text(model.configuration.effective.photoSize.title(isFront: model.configuration.isFront)).font(.system(size: 16, weight: .medium))
                Text("MP").font(.system(size: 11, weight: .medium))
            }
            .foregroundStyle(tint(model.configuration.effective.photoSize != .mp12))
        case .macro:
            Image(systemName: "camera.macro").foregroundStyle(tint(model.configuration.macro && model.isMacroAvailable))
                .opacity(model.isMacroAvailable ? 1 : 0.4)
        case .framing:
            Image(systemName: model.isLandscapeFrame ? "person.crop.rectangle" : "person.crop.rectangle.portrait")
                .foregroundStyle(tint(model.configuration.framing != .portrait))
        case .settings:
            Image(systemName: "gearshape")
        }
    }
}

private extension ControlIcon {
    func tint(_ isOn: Bool) -> Color { isOn ? CameraTheme.accent : .white }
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
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(115), spacing: 0), count: 3), spacing: 22) {
                ForEach(model.controls) { control in
                    Button { isEditing ? pin(control) : select(control) } label: { label(control) }
                        .accessibilityLabel(control.title)
                }
            }
            .padding(.top, 8).padding(.bottom, 30)
        }
        .scrollIndicatorsFlash(onAppear: true)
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
                PanelOption(title: value.shortTitle,
                       selected: model.configuration.effective.resolution == value,
                       available: model.isAvailable(value)) {
                    model.update { $0.setResolution(value) }
                }
            })
            row("CUADROS", y: 127, options: CameraConfiguration.frameRates.map { fps in
                PanelOption(title: "\(fps)", selected: model.configuration.effective.fps == fps,
                       available: model.configuration.isDual ? fps == 60 : isTimelapse ? fps == 30 : model.isAvailable { $0.setFPS(fps) }) {
                    model.setFrameRate(fps)
                }
            })
            row("CÓDEC", y: 171, options: [(CameraConfiguration.Codec.h264, "H.264"), (.hevc, "HEVC")].map { codec, title in
                PanelOption(title: title, selected: model.configuration.effective.codec == codec,
                       available: codec == .hevc || !(model.configuration.effective.hdr || isTimelapse)) {
                    model.update { $0.codec = codec }
                }
            })
            row("HDR", y: 215, options: [false, true].map { hdr in
                PanelOption(title: hdr ? "SÍ" : "NO", selected: model.configuration.effective.hdr == hdr,
                       available: model.configuration.isDual || isTimelapse ? !hdr : model.isAvailable { $0.setHDR(hdr) }) {
                    model.update { $0.setHDR(hdr) }
                }
            })
        }
        .modifier(PanelBackground(rect: rect))
    }

    private var isTimelapse: Bool { model.configuration.isTimelapse }

    private func row(_ title: String, y: CGFloat, options: [PanelOption]) -> some View {
        PanelRow(model: model, title: title, options: options.map { option in
            var option = option
            // Lo que se ve elegido puede ser un valor fijo del modo: tocarlo no debe cambiar los ajustes de VIDEO.
            if option.selected { option.action = {} }
            option.reason = model.configuration.isDual ? "Captura dual graba en 1080p a 60 fps, sin HDR."
                : isTimelapse ? "Time-lapse graba a 30 fps en HEVC, sin HDR."
                : model.isCine ? "CINE graba en HD o 4K, hasta 30 fps."
                : "\(option.title) no está disponible con \(model.configuration.fps) fps en este iPhone."
            return option
        })
        .padding(.leading, 26)
        .frame(width: 386)
        .position(x: 193, y: y)
    }
}

/// Opción de un panel. Si no está disponible, se ve atenuada y explica el motivo al tocarla.
struct PanelOption: Identifiable {
    let title: String
    let selected: Bool
    var available = true
    var reason = ""
    var action: () -> Void
    var id: String { title }
}

struct PanelRow: View {
    let model: CameraModel
    let title: String
    let options: [PanelOption]

    var body: some View {
        HStack(spacing: 0) {
            if !title.isEmpty { Text(title).font(.system(size: 13)).tracking(0.8).frame(width: 112, alignment: .leading) }
            ForEach(options) { option in
                Button { if option.available { option.action() } else { model.notice = option.reason } } label: {
                    HStack(spacing: 3) {
                        if option.selected { Circle().frame(width: 6, height: 6) }
                        Text(option.title).font(.system(size: title.isEmpty && options.count > 3 ? 14 : 16, weight: .medium)).lineLimit(1).minimumScaleFactor(0.7)
                    }
                    .foregroundStyle(option.selected ? CameraTheme.accent : .white)
                    .opacity(option.available ? 1 : 0.35)
                    .frame(minWidth: title.isEmpty ? 0 : options.count > 3 ? 48 : 70, maxWidth: title.isEmpty ? .infinity : nil, minHeight: 44)
                    .contentShape(.rect)
                }
                .accessibilityAddTraits(option.selected ? .isSelected : [])
            }
            if !title.isEmpty { Spacer(minLength: 0) }
        }
    }
}

/// Panel bajo con una fila de opciones y una nota que explica su efecto.
struct OptionsPanel: View {
    let model: CameraModel
    let title: String
    let options: [PanelOption]
    /// Segunda fila, para los valores de la opción elegida.
    var values: [PanelOption] = []
    var note = ""
    let close: () -> Void

    var body: some View {
        VStack(spacing: 4) {
            PanelHeader(title: title, close: close)
            PanelRow(model: model, title: "", options: options)
            if !values.isEmpty { PanelRow(model: model, title: "", options: values) }
            if !note.isEmpty { Text(note).font(.system(size: 13)).foregroundStyle(.white.opacity(0.7)) }
        }
        .padding(.horizontal, 24)
        .modifier(PanelBackground(rect: CGRect(x: 8, y: values.isEmpty ? 714 : 664, width: 386, height: values.isEmpty ? 150 : 200)))
    }
}

private struct PanelHeader: View {
    let title: String
    let close: () -> Void

    var body: some View {
        HStack {
            Button(action: close) {
                Image(systemName: "xmark").frame(width: 36, height: 36).background(.black.opacity(0.35), in: .circle)
            }
            .accessibilityLabel("Cerrar")
            Spacer()
            Text(title).font(.system(size: 15)).tracking(0.8)
            Spacer()
            Color.clear.frame(width: 36, height: 36)
        }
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

/// Apertura simulada de CINE y Retrato: un número menor desenfoca más el fondo.
struct AperturePanel: View {
    private static let stops: [Float] = [2, 2.8, 4, 5.6, 8, 11, 16]

    let model: CameraModel
    let close: () -> Void

    var body: some View {
        OptionsPanel(model: model, title: "APERTURA", options: Self.stops.map { stop in
            PanelOption(title: stop.formatted(.number.precision(.fractionLength(0...1))), selected: model.aperture == stop) { model.setAperture(stop) }
        }, note: model.isCine ? "" : "El desenfoque se aplica al guardar.", close: close)
    }
}

/// Tipo de video del modo VIDEO, con los valores del tipo elegido.
struct KindPanel: View {
    let model: CameraModel
    let close: () -> Void

    var body: some View {
        let configuration = model.configuration
        OptionsPanel(model: model, title: "TIPO DE VIDEO", options: VideoKind.allCases.map { kind in
            PanelOption(title: kind.title, selected: configuration.kind == kind) { model.setKind(kind) }
        }, values: values, note: note, close: close)
    }

    private var values: [PanelOption] {
        let configuration = model.configuration
        return switch configuration.kind {
        case .slow: [120, 240].map { fps in
            PanelOption(title: "\(fps) fps", selected: configuration.effective.fps == fps, available: fps == 120 || !configuration.isFront,
                        reason: "La cámara frontal graba hasta 120 fps.") { model.update { $0.slowFPS = fps } }
        }
        case .timelapse: [15, 30, 60, 120].map { speed in
            PanelOption(title: "\(speed)×", selected: configuration.timelapseSpeed == speed) { model.update { $0.timelapseSpeed = speed } }
        }
        default: []
        }
    }

    private var note: String {
        switch model.configuration.kind {
        case .normal: "Reproduce a la misma velocidad."
        case .slow: "\(model.configuration.effective.fps) fps: 1 segundo dura \(model.configuration.effective.fps / 30) s."
        case .timelapse: "\(model.configuration.timelapseSpeed)×: 1 minuto dura \((60 / Double(model.configuration.timelapseSpeed)).formatted()) s."
        case .spatial: "Se graba en horizontal y se ve en 3D en Apple Vision Pro."
        }
    }
}
