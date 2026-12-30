import AVKit
import SwiftUI

/// Pantalla principal: réplica de la app Cámara con los modos CINE, VIDEO y FOTO.
struct CameraView: View {
    private enum Panel { case none, controls, format, exposure, aperture, kind, aspect, timer, size, framing }

    @State private var model: CameraModel
    /// Con el iPhone bloqueado, pide desbloquear y abre la app.
    private let openApp: (() -> Void)?
    @State private var panel = Panel.none
    @State private var isEditing = false
    @State private var showsReview = false
    @State private var showsSettings = false
    @State private var focusPoint: CGPoint?
    @State private var holdsShutter = false
    @State private var pinchStart: Double?
    @State private var dialStart: Double?
    @State private var biasStart: Float?
    @AppStorage("topBar") private var topBar = CameraControl.defaultTopBar
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL

    init(model: CameraModel, openApp: (() -> Void)? = nil) {
        _model = State(initialValue: model)
        self.openApp = openApp
    }

    var body: some View {
        GeometryReader { geometry in
            canvas
                .frame(width: CameraTheme.canvas.width, height: CameraTheme.canvas.height)
                .scaleEffect(min(geometry.size.width / CameraTheme.canvas.width, geometry.size.height / CameraTheme.canvas.height))
                .position(x: geometry.size.width / 2, y: geometry.size.height / 2)
        }
        .ignoresSafeArea()
        .background(.black)
        .foregroundStyle(.white)
        .buttonStyle(.plain)
        .statusBarHidden()
        .persistentSystemOverlays(.hidden)
        .preferredColorScheme(.dark)
        .onCameraCaptureEvent { if $0.phase == .ended { model.pressShutter() } }
        .sheet(isPresented: $showsReview) { ClipReviewView(model: model) }
        .sheet(isPresented: $showsSettings) { SettingsSheet(model: model, isLocked: openApp != nil) }
        .task {
            Horizon.shared.start()
            await model.start()
            await model.adoptLockedClips()
        }
        .task { await model.watchLockedClips() }
        .onChange(of: scenePhase) {
            if scenePhase == .active {
                Task {
                    await model.start()
                    await model.adoptLockedClips()
                }
            }
            if scenePhase == .background { model.appDidEnterBackground() }
        }
        .animation(.default, value: Horizon.shared.turn)
        .onChange(of: model.configuration.level, initial: true) { Horizon.shared.measuresTilt = model.configuration.level }
        // El aviso solo caduca con la app a la vista, para que se lea al volver.
        .task(id: "\(scenePhase) \(model.notice ?? "")") {
            guard model.notice != nil, scenePhase == .active else { return }
            try? await Task.sleep(for: .seconds(3))
            if !Task.isCancelled { model.notice = nil }
        }
    }

    private var canvas: some View {
        ZStack {
            preview
            if model.isRecording { timer } else { topBarItems }
            if let countdown = model.countdown {
                Text("\(countdown)").font(.system(size: 140, weight: .thin)).monospacedDigit().shadow(radius: 8)
                    .contentTransition(.numericText()).position(x: 201, y: previewArea.midY).allowsHitTesting(false)
                    .onChange(of: countdown, initial: true) { AccessibilityNotification.Announcement("\(countdown)").post() }
            }
            // Con el iPhone bloqueado no se abren enlaces.
            if let link = model.link, openApp == nil, isPhoto, panel == .none {
                Button { openURL(link) } label: {
                    Label(link.host() ?? "", systemImage: "qrcode").font(.system(size: 14, weight: .semibold)).lineLimit(1)
                        .foregroundStyle(.black).padding(.horizontal, 14).frame(height: 36).background(CameraTheme.accent, in: .capsule)
                        .frame(maxWidth: 340, minHeight: 44).contentShape(.rect)
                }
                .position(x: 201, y: 580)
                .accessibilityLabel("Abrir \(link.host() ?? "enlace")")
            }
            if let notice = model.notice {
                Text(notice).font(.system(size: 14, weight: .medium)).multilineTextAlignment(.center)
                    .padding(.horizontal, 14).padding(.vertical, 8).glassEffect()
                    .frame(width: 340).position(x: 201, y: 135)
            }
            if panel == .none {
                if dialStart != nil {
                    ZoomDial(zoom: model.zoom, range: model.zoomRange)
                        .position(x: 201, y: 585 + 145).allowsHitTesting(false)
                }
                zoomButtons.opacity(dialStart == nil ? 1 : 0)
                shutter
                if model.isRecording {
                    pauseButton
                    photoButton.position(CameraTheme.dots)
                } else {
                    dotsButton
                    bottomBar
                    if model.configuration.isDual { photoButton.position(CameraTheme.pause) }
                }
            }
            switch panel {
            case .none: EmptyView()
            case .controls:
                ControlsPanel(model: model, isEditing: isEditing, topBar: $topBar, select: select, close: close)
                Button { isEditing.toggle() } label: {
                    Text(isEditing ? "Listo" : "Editar").font(.system(size: 14, weight: .medium))
                        .padding(.horizontal, 14).frame(height: 28).glassEffect()
                        .frame(minHeight: 44).contentShape(.rect)
                }
                // Más arriba, iOS intercepta los toques de la barra de estado.
                .position(x: 48, y: CameraTheme.topBarY)
            case .format: FormatPanel(model: model, close: close)
            case .exposure: ExposurePanel(model: model, close: close)
            case .aperture: AperturePanel(model: model, close: close)
            case .kind: KindPanel(model: model, close: close)
            case .aspect:
                OptionsPanel(model: model, title: "RELACIÓN DE ASPECTO", options: PhotoAspect.allCases.map { aspect in
                    PanelOption(title: aspect.rawValue, selected: model.configuration.aspect == aspect) { model.update { $0.aspect = aspect } }
                }, close: close)
            case .timer:
                OptionsPanel(model: model, title: "TEMPORIZADOR", options: [0, 3, 5, 10].map { seconds in
                    PanelOption(title: seconds == 0 ? "NO" : "\(seconds) s", selected: model.configuration.timer == seconds) { model.setTimer(seconds) }
                }, close: close)
            case .size:
                OptionsPanel(model: model, title: "RESOLUCIÓN", options: PhotoSize.allCases.map { size in
                    let title = size.title(isFront: model.configuration.isFront) + " MP"
                    return PanelOption(title: title, selected: model.configuration.effective.photoSize == size,
                                       available: !(model.configuration.isFront && size == .mp48),
                                       reason: "\(title) no está disponible con esta cámara.") { model.update { $0.photoSize = size } }
                }, note: "Fotos termina las de 24 y 18 MP después de guardarlas.", close: close)
            case .framing:
                OptionsPanel(model: model, title: "ENCUADRE", options: FrontFraming.allCases.map { framing in
                    PanelOption(title: framing.title, selected: model.configuration.framing == framing) { model.setFraming(framing) }
                }, note: "Horizontal no requiere girar el iPhone.", close: close)
            }
            if case .denied = model.state {
                message("Permite el acceso a la cámara en Ajustes.")
            }
            if case .error(let text) = model.state {
                VStack(spacing: 16) {
                    Text(text).multilineTextAlignment(.center)
                    Button("Reintentar") { Task { await model.start() } }.buttonStyle(.glassProminent)
                    if let openApp { Button("Abrir la app", action: openApp).buttonStyle(.glass) }
                }
                .frame(width: 300).position(x: 201, y: 420)
            }
        }
    }

    // MARK: - Vista previa

    private var preview: some View {
        CameraPreview(layer: model.previewLayer) { device, view, locked in
            if panel != .none { close() } else {
                model.focus(at: device, locked: locked)
                focusPoint = view
            }
        }
        .gesture(MagnifyGesture()
            .onChanged { value in
                if pinchStart == nil { pinchStart = model.zoom }
                model.setZoom((pinchStart ?? 1) * value.magnification)
            }
            .onEnded { _ in pinchStart = nil })
        .simultaneousGesture(DragGesture(minimumDistance: 10)
            .onChanged { value in
                guard focusPoint != nil, pinchStart == nil else { return }
                if biasStart == nil { biasStart = model.focusBias }
                model.setFocusBias((biasStart ?? 0) - Float(value.translation.height / 120))
            }
            .onEnded { _ in biasStart = nil })
        .overlay(alignment: .top) {
            if model.isFocusLocked, model.notice == nil {
                Text("BLOQUEO AE/AF").font(.system(size: 13, weight: .semibold)).foregroundStyle(.black)
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(CameraTheme.accent, in: .rect(cornerRadius: 4)).padding(.top, 56)
            }
        }
        .overlay(alignment: .topLeading) {
            if let focusPoint {
                ZStack {
                    Rectangle().stroke(CameraTheme.accent, lineWidth: 1).frame(width: 76, height: 76)
                    Image(systemName: "sun.max.fill").font(.system(size: 18)).foregroundStyle(CameraTheme.accent)
                        .offset(x: focusPoint.x > 330 ? -54 : 54, y: CGFloat(-model.focusBias) * 30)
                }
                .position(focusPoint).allowsHitTesting(false)
                .task(id: "\(focusPoint) \(model.focusBias) \(model.isFocusLocked)") {
                    try? await Task.sleep(for: .seconds(3))
                    if !Task.isCancelled, !model.isFocusLocked { self.focusPoint = nil }
                }
            }
        }
        .accessibilityLabel("Vista previa de la cámara")
        .overlay { CompositionOverlay(grid: model.configuration.grid, level: model.configuration.level) }
        .overlay { if model.isCine { SubjectBoxes(model: model) } }
        .overlay { if model.configuration.isDual { DualInset(model: model) } }
        .overlay { Color.black.opacity(model.isTakingPhoto && !model.isRecording ? 0.6 : 0).allowsHitTesting(false) }
        .frame(width: previewArea.width, height: previewArea.height)
        .clipped()
        .position(x: previewArea.midX, y: previewArea.midY)
        .animation(.snappy, value: previewArea)
    }

    private var previewArea: CGRect {
        isPhoto ? CameraTheme.photoArea(model.configuration.aspect, isLandscape: model.isLandscapeFrame) : CameraTheme.preview
    }

    // MARK: - Barras y botones

    private var topBarItems: some View {
        HStack(spacing: 0) {
            ForEach(topBarControls) { control in
                Button { if !isEditing { select(control) } } label: {
                    ControlIcon(control: control, model: model)
                        .font(.system(size: 22))
                        .rotationEffect(deviceAngle)
                        .frame(width: CameraTheme.topItemWidth, height: 44)
                        .contentShape(.rect)
                }
                .accessibilityLabel(control.title)
                .modifier(Reorderable(control: control, visible: topBarControls, topBar: $topBar, isEnabled: isEditing))
            }
        }
        .position(x: 201, y: CameraTheme.topBarY)
    }

    /// En CINE la apertura siempre queda a la vista.
    private var topBarControls: [CameraControl] {
        let controls = CameraControl.decode(topBar).filter(model.controls.contains)
        return model.isCine && !controls.contains(.aperture) ? controls + [.aperture] : controls
    }

    private var timer: some View {
        Text(Duration.seconds(model.seconds), format: .time(pattern: .hourMinuteSecond(padHourToLength: 2)))
            .font(.system(size: 17, weight: .medium)).monospacedDigit()
            .padding(.horizontal, 10).padding(.vertical, 4)
            .background(model.state == .paused ? Color.gray : CameraTheme.record, in: .rect(cornerRadius: 8))
            .position(x: 201, y: CameraTheme.topBarY)
    }

    private var zoomButtons: some View {
        ZStack {
            let values = ([0.5, 1, 2] + (model.zoomRange.upperBound == 3 ? [3] : [])).filter(model.zoomRange.contains)
            ForEach(Array(values.enumerated()), id: \.element) { index, value in
                let selected = value == (values.last { $0 <= model.zoom } ?? values.first)
                let label = value == 0.5 ? ".5" : "\(Int(value))"
                let current = model.zoom < 1 ? String(format: "%.1f", model.zoom).replacingOccurrences(of: "0.", with: ".")
                    : model.zoom.formatted(.number.precision(.fractionLength(0...1)))
                Button { model.setZoom(value) } label: {
                    Text(selected ? current + "×" : label)
                        .font(.system(size: selected ? 14 : 13, weight: .semibold))
                        .foregroundStyle(selected ? CameraTheme.accent : .white)
                        .rotationEffect(deviceAngle)
                        .frame(width: selected ? 38 : 30, height: selected ? 38 : 30)
                        .background(.black.opacity(selected ? 0.45 : 0.2), in: .circle)
                        .frame(width: 39, height: 44)
                        .contentShape(.rect)
                }
                .position(x: 201 + (CGFloat(index) - CGFloat(values.count - 1) / 2) * 39, y: CameraTheme.zoomY)
                .accessibilityLabel("Zoom \(label)")
            }
        }
        // Mantener presionado o deslizar abre el dial; un toque breve llega al botón.
        .highPriorityGesture(ExclusiveGesture(
            DragGesture(minimumDistance: 10),
            LongPressGesture(minimumDuration: 0.3).sequenced(before: DragGesture(minimumDistance: 0)))
            .onChanged { value in
                switch value {
                case .first(let drag): turnDial(drag.translation.width)
                case .second(.second(_, let drag)): turnDial(drag?.translation.width ?? 0)
                default: break
                }
            }
            .onEnded { _ in dialStart = nil })
    }

    private func turnDial(_ width: CGFloat) {
        if dialStart == nil { dialStart = model.zoom }
        model.setZoom(ZoomDial.zoom(from: dialStart ?? 1, dragged: width))
    }

    private var shutter: some View {
        Button { if holdsShutter { holdsShutter = false } else { model.pressShutter() } } label: {
            ZStack {
                Circle().fill(.gray.opacity(0.55))
                RoundedRectangle(cornerRadius: model.isRecording ? 8 : 34)
                    .fill(isPhoto ? .white : CameraTheme.record)
                    .frame(width: model.isRecording ? 34 : 68, height: model.isRecording ? 34 : 68)
            }
            .frame(width: CameraTheme.shutterSize, height: CameraTheme.shutterSize)
            .animation(.snappy, value: model.isRecording)
            .overlay { if model.isBursting { Text("\(model.burstCount)").font(.system(size: 26, weight: .semibold)).monospacedDigit().foregroundStyle(.black) } }
        }
        .buttonStyle(HoldStyle { isHeld in
            // Mantener presionado en FOTO toma una ráfaga; al soltar, el botón no debe tomar otra foto.
            if isHeld, isPhoto {
                holdsShutter = true
                model.startBurst()
            } else { model.endBurst() }
        } pressed: { holdsShutter = false })
        .position(CameraTheme.shutter)
        .accessibilityHint(isPhoto ? "Mantén presionado para tomar una ráfaga" : "")
        .accessibilityLabel(isPhoto ? "Tomar foto" : model.isRecording ? "Detener grabación" : "Grabar")
    }

    private var isPhoto: Bool { model.configuration.mode == .photo }

    private var pauseButton: some View {
        circleButton(model.state == .paused ? "record.circle" : "pause.fill",
                     label: model.state == .paused ? "Reanudar" : "Pausar") { model.togglePause() }
            .position(CameraTheme.pause)
    }

    private var photoButton: some View {
        Button { model.takePhoto() } label: {
            Circle().fill(.white).padding(4).overlay(Circle().stroke(.white, lineWidth: 2))
                .frame(width: CameraTheme.sideButton, height: CameraTheme.sideButton)
        }
        .disabled(!model.canTakePhoto)
        .accessibilityLabel("Tomar foto")
    }

    private var dotsButton: some View {
        Button { panel = .controls } label: {
            Grid(horizontalSpacing: 4, verticalSpacing: 4) {
                ForEach(0..<2) { _ in GridRow { ForEach(0..<3) { _ in Circle().frame(width: 5, height: 5) } } }
            }
            .rotationEffect(deviceAngle)
            .frame(width: CameraTheme.sideButton, height: CameraTheme.sideButton)
            .glassEffect(.regular.interactive(), in: .circle)
        }
        .accessibilityLabel("Controles")
        .position(CameraTheme.dots)
    }

    private var bottomBar: some View {
        ZStack {
            Button { if let openApp { openApp() } else { showsReview = true } } label: {
                Group {
                    if let image = model.thumbnail { Image(uiImage: image).resizable().scaledToFill() } else { Color.white.opacity(0.1) }
                }
                .frame(width: CameraTheme.sideButton, height: CameraTheme.sideButton)
                .clipShape(.circle)
                .rotationEffect(deviceAngle)
            }
            .position(x: 58, y: CameraTheme.bottomY)
            .accessibilityLabel(model.lastPhoto == nil ? "Último video" : "Última foto")

            HStack(spacing: 0) {
                ForEach(CaptureMode.allCases, id: \.self) { mode($0) }
            }
            .frame(width: 218, height: CameraTheme.sideButton)
            .glassEffect()
            .position(x: 201, y: CameraTheme.bottomY)

            circleButton("arrow.triangle.2.circlepath", label: "Cambiar de cámara") { model.flipCamera() }
                .opacity(model.configuration.isDual || model.configuration.isSpatial ? 0.4 : 1)
                .position(x: 344, y: CameraTheme.bottomY)
        }
    }

    private func mode(_ mode: CaptureMode) -> some View {
        let selected = model.configuration.mode == mode
        return Button {
            focusPoint = nil
            model.setMode(mode)
        } label: {
            Text(mode.title)
                .font(.system(size: 14, weight: .semibold)).lineLimit(1).fixedSize()
                .foregroundStyle(selected ? CameraTheme.accent : .white.opacity(0.7))
                .frame(width: selected ? 82 : 68, height: CameraTheme.sideButton)
                .background(selected ? Color.white.opacity(0.12) : .clear, in: .capsule)
                .clipped()
        }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func circleButton(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 20, weight: .semibold))
                .rotationEffect(deviceAngle)
                .frame(width: CameraTheme.sideButton, height: CameraTheme.sideButton)
                .glassEffect(.regular.interactive(), in: .circle)
        }
        .accessibilityLabel(label)
    }

    private func message(_ text: String) -> some View {
        VStack(spacing: 16) {
            Text(text).multilineTextAlignment(.center)
            Button(openApp == nil ? "Abrir Ajustes" : "Abrir la app") {
                if let openApp { return openApp() }
                openURL(URL(string: UIApplication.openSettingsURLString)!)
            }
                .buttonStyle(.glassProminent)
        }
        .frame(width: 300).position(x: 201, y: 420)
    }

    // MARK: - Acciones

    private func select(_ control: CameraControl) {
        switch control {
        case .flash: model.cycleTorch()
        case .exposure: panel = .exposure
        case .action: model.toggleAction()
        case .dualCapture: model.toggleDual()
        case .format: if let reason = model.fixedFormat { model.notice = reason } else { panel = .format }
        case .kind: panel = .kind
        case .aperture: panel = .aperture
        case .portrait: model.update { $0.portrait.toggle() }
        case .live: model.update { $0.live.toggle() }
        case .macro: model.toggleMacro()
        case .aspect: panel = .aspect
        case .timer: panel = .timer
        case .size: panel = .size
        case .framing: panel = .framing
        case .settings: showsSettings = true
        }
    }

    private func close() {
        panel = .none
        isEditing = false
    }

    /// La interfaz queda en vertical; solo giran los íconos.
    private var deviceAngle: Angle { .degrees(-Horizon.shared.turn.degrees) }
}

/// Avisa cuando el botón lleva 0.3 s presionado y cuando se suelta.
private struct HoldStyle: ButtonStyle {
    let held: (Bool) -> Void
    let pressed: () -> Void

    init(held: @escaping (Bool) -> Void, pressed: @escaping () -> Void) { (self.held, self.pressed) = (held, pressed) }

    func makeBody(configuration: Configuration) -> some View {
        configuration.label.task(id: configuration.isPressed) {
            guard configuration.isPressed else { return held(false) }
            pressed()
            try? await Task.sleep(for: .milliseconds(300))
            if !Task.isCancelled { held(true) }
        }
    }
}

/// Patrón Decorador: en modo edición permite arrastrar un acceso para cambiar su orden.
private struct Reorderable: ViewModifier {
    let control: CameraControl
    let visible: [CameraControl]
    @Binding var topBar: String
    let isEnabled: Bool

    func body(content: Content) -> some View {
        if isEnabled {
            content
                .draggable(control.rawValue)
                .dropDestination(for: String.self) { items, _ in
                    guard let moved = items.first.flatMap(CameraControl.init(rawValue:)) else { return false }
                    topBar = CameraControl.moving(moved, to: control, in: topBar)
                    return true
                }
                .accessibilityAction(named: "Mover a la izquierda") { topBar = CameraControl.moving(control, by: -1, in: topBar, visible: visible) }
                .accessibilityAction(named: "Mover a la derecha") { topBar = CameraControl.moving(control, by: 1, in: topBar, visible: visible) }
        } else {
            content
        }
    }
}
