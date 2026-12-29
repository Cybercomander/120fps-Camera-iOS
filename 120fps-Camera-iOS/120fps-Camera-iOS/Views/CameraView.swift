import AVKit
import SwiftUI

/// Pantalla principal: réplica del modo Video de la app Cámara.
struct CameraView: View {
    private enum Panel { case none, controls, format, exposure }

    @State private var model = CameraModel()
    @State private var panel = Panel.none
    @State private var isEditing = false
    @State private var showsReview = false
    @State private var focusPoint: CGPoint?
    @State private var pinchStart: Double?
    @State private var dialStart: Double?
    @State private var biasStart: Float?
    @State private var deviceAngle = Angle.zero
    @AppStorage("topBar") private var topBar = CameraControl.defaultTopBar
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL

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
        .onCameraCaptureEvent { if $0.phase == .ended { model.toggleRecording() } }
        .sheet(isPresented: $showsReview) { ClipReviewView(model: model) }
        .task {
            UIApplication.shared.isIdleTimerDisabled = true
            UIDevice.current.beginGeneratingDeviceOrientationNotifications()
            await model.start()
        }
        .onChange(of: scenePhase) {
            if scenePhase == .active { Task { await model.start() } }
            if scenePhase == .background { model.appDidEnterBackground() }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIDevice.orientationDidChangeNotification)) { _ in rotateIcons() }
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
            if let notice = model.notice {
                Text(notice).font(.system(size: 14, weight: .medium)).multilineTextAlignment(.center)
                    .padding(.horizontal, 14).padding(.vertical, 8).glassEffect()
                    .frame(width: 340).position(x: 201, y: 135)
            }
            if panel == .none {
                if dialStart != nil {
                    ZoomDial(zoom: model.zoom, isFront: model.configuration.isFront)
                        .position(x: 201, y: 585 + 145).allowsHitTesting(false)
                }
                zoomButtons.opacity(dialStart == nil ? 1 : 0)
                shutter
                if model.isRecording { pauseButton; photoButton } else { dotsButton; bottomBar }
            }
            switch panel {
            case .none: EmptyView()
            case .controls:
                ControlsPanel(model: model, isEditing: isEditing, topBar: $topBar, select: select)
                    .gesture(DragGesture().onEnded { if $0.translation.height > 40 { close() } })
                Button { isEditing.toggle() } label: {
                    Text(isEditing ? "Listo" : "Editar").font(.system(size: 14, weight: .medium))
                        .padding(.horizontal, 14).frame(height: 28).glassEffect()
                        .frame(minHeight: 44).contentShape(.rect)
                }
                // Más arriba, iOS intercepta los toques de la barra de estado.
                .position(x: 48, y: CameraTheme.topBarY)
            case .format: FormatPanel(model: model, close: close)
            case .exposure: ExposurePanel(model: model, close: close)
            }
            if case .denied = model.state {
                message("Permite el acceso a la cámara en Ajustes.")
            }
            if case .error(let text) = model.state {
                VStack(spacing: 16) {
                    Text(text).multilineTextAlignment(.center)
                    Button("Reintentar") { Task { await model.start() } }.buttonStyle(.glassProminent)
                }
                .frame(width: 300).position(x: 201, y: 420)
            }
        }
    }

    // MARK: - Vista previa

    private var preview: some View {
        CameraPreview(session: model.service.session) { device, view, locked in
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
        .frame(width: CameraTheme.preview.width, height: CameraTheme.preview.height)
        .clipped()
        .position(x: CameraTheme.preview.midX, y: CameraTheme.preview.midY)
        .accessibilityLabel("Vista previa de la cámara")
    }

    // MARK: - Barras y botones

    private var topBarItems: some View {
        HStack(spacing: 0) {
            ForEach(CameraControl.decode(topBar)) { control in
                Button { if !isEditing { select(control) } } label: {
                    ControlIcon(control: control, model: model)
                        .font(.system(size: 22))
                        .rotationEffect(deviceAngle)
                        .frame(width: CameraTheme.topItemWidth, height: 44)
                        .contentShape(.rect)
                }
                .accessibilityLabel(control.title)
                .modifier(Reorderable(control: control, topBar: $topBar, isEnabled: isEditing))
            }
        }
        .position(x: 201, y: CameraTheme.topBarY)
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
            ForEach(model.configuration.isFront ? [1.0] : [0.5, 1, 2], id: \.self) { value in
                let selected = value == 1 ? (model.zoom >= 1 && model.zoom < 2) : value == 2 ? model.zoom >= 2 : model.zoom < 1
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
                .position(x: model.configuration.isFront ? 201 : 201 + (value == 0.5 ? -39 : value == 2 ? 39 : 0), y: CameraTheme.zoomY)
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
        Button { model.toggleRecording() } label: {
            ZStack {
                Circle().fill(.gray.opacity(0.55))
                RoundedRectangle(cornerRadius: model.isRecording ? 8 : 34)
                    .fill(CameraTheme.record)
                    .frame(width: model.isRecording ? 34 : 68, height: model.isRecording ? 34 : 68)
            }
            .frame(width: CameraTheme.shutterSize, height: CameraTheme.shutterSize)
            .animation(.snappy, value: model.isRecording)
        }
        .position(CameraTheme.shutter)
        .accessibilityLabel(model.isRecording ? "Detener grabación" : "Grabar")
    }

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
        .accessibilityLabel("Tomar foto")
        .position(CameraTheme.dots)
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
            Button { showsReview = true } label: {
                Group {
                    if let image = model.thumbnail { Image(uiImage: image).resizable().scaledToFill() } else { Color.white.opacity(0.1) }
                }
                .frame(width: CameraTheme.sideButton, height: CameraTheme.sideButton)
                .clipShape(.circle)
                .rotationEffect(deviceAngle)
            }
            .position(x: 58, y: CameraTheme.bottomY)
            .accessibilityLabel("Último video")

            HStack(spacing: 0) {
                mode("CINE", selected: false)
                mode("VIDEO", selected: true)
                mode("FOTO", selected: false)
            }
            .frame(width: 218, height: CameraTheme.sideButton)
            .glassEffect()
            .position(x: 201, y: CameraTheme.bottomY)

            circleButton("arrow.triangle.2.circlepath", label: "Cambiar de cámara") { model.flipCamera() }
                .position(x: 344, y: CameraTheme.bottomY)
        }
    }

    private func mode(_ title: String, selected: Bool) -> some View {
        Button { if !selected { model.notice = "Esta versión solo tiene el modo Video." } } label: {
            Text(title)
                .font(.system(size: 14, weight: .semibold)).lineLimit(1).fixedSize()
                .foregroundStyle(selected ? CameraTheme.accent : .white.opacity(0.4))
                .frame(width: selected ? 82 : 68, height: CameraTheme.sideButton)
                .background(selected ? Color.white.opacity(0.12) : .clear, in: .capsule)
                .clipped()
        }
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
            Button("Abrir Ajustes") { openURL(URL(string: UIApplication.openSettingsURLString)!) }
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
        case .dualCapture: model.notice = "Captura dual no está en esta versión."
        case .format: panel = .format
        }
    }

    private func close() {
        panel = .none
        isEditing = false
    }

    /// La interfaz queda en vertical; solo giran los íconos.
    private func rotateIcons() {
        let angle: Angle? = switch UIDevice.current.orientation {
        case .portrait: .zero
        case .landscapeLeft: .degrees(90)
        case .landscapeRight: .degrees(-90)
        default: nil
        }
        if let angle { withAnimation { deviceAngle = angle } }
    }
}

/// Patrón Decorador: en modo edición permite arrastrar un acceso para cambiar su orden.
private struct Reorderable: ViewModifier {
    let control: CameraControl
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
                .accessibilityAction(named: "Mover a la izquierda") { topBar = CameraControl.moving(control, by: -1, in: topBar) }
                .accessibilityAction(named: "Mover a la derecha") { topBar = CameraControl.moving(control, by: 1, in: topBar) }
        } else {
            content
        }
    }
}
