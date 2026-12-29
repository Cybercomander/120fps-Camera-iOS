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
                zoomButtons
                shutter
                if model.isRecording { pauseButton } else { dotsButton; bottomBar }
            }
            switch panel {
            case .none: EmptyView()
            case .controls:
                Button(isEditing ? "Listo" : "Editar") { isEditing.toggle() }
                    .font(.system(size: 14, weight: .medium))
                    .padding(.horizontal, 14).frame(height: 28).glassEffect()
                    .position(x: 69, y: 32)
                ControlsPanel(model: model, isEditing: isEditing, topBar: $topBar, select: select)
                    .gesture(DragGesture().onEnded { if $0.translation.height > 40 { close() } })
            case .format: FormatPanel(model: model, close: close)
            case .exposure: ExposurePanel(model: model, close: close)
            }
            if case .denied = model.state {
                message("Permite el acceso a la cámara en Ajustes.")
            }
            if case .error(let text) = model.state { message(text) }
        }
    }

    // MARK: - Vista previa

    private var preview: some View {
        CameraPreview(session: model.service.session) { device, view in
            if panel != .none { close() } else {
                model.focus(at: device)
                focusPoint = view
            }
        }
        .gesture(MagnifyGesture()
            .onChanged { value in
                if pinchStart == nil { pinchStart = model.zoom }
                model.setZoom((pinchStart ?? 1) * value.magnification)
            }
            .onEnded { _ in pinchStart = nil })
        .overlay(alignment: .topLeading) {
            if let focusPoint {
                Rectangle().stroke(CameraTheme.accent, lineWidth: 1).frame(width: 76, height: 76)
                    .position(focusPoint).allowsHitTesting(false)
                    .task(id: focusPoint.x + focusPoint.y) {
                        try? await Task.sleep(for: .seconds(1.5))
                        if !Task.isCancelled { self.focusPoint = nil }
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
                Button { select(control) } label: {
                    ControlIcon(control: control, model: model)
                        .font(.system(size: 22))
                        .rotationEffect(deviceAngle)
                        .frame(width: CameraTheme.topItemWidth, height: 44)
                        .contentShape(.rect)
                }
                .accessibilityLabel(control.title)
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
                mode("CINEMÁTICO", selected: false)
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
