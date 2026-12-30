import AVFoundation

/// Operaciones comunes de los motores de captura. Patrón Fachada: la interfaz no distingue si hay una o dos cámaras.
nonisolated protocol CameraEngine: ClipRecorder {
    func apply(_ requested: CameraConfiguration) async throws -> (configuration: CameraConfiguration, notice: String?)
    func start() async
    /// Libera las cámaras: dos sesiones a la vez se las quitan.
    func stop() async
    func pause() async
    func resume() async
    func setZoom(_ factor: Double) async
    func setTorch(_ mode: AVCaptureDevice.TorchMode) async
    func setExposureBias(_ bias: Float) async
    func focus(at point: CGPoint, locked: Bool) async
}

/// Ajustes de la cámara compartidos por ambos motores. Cada uno consulta el soporte antes de asignar.
nonisolated extension AVCaptureDevice {
    /// Giro para que la imagen salga derecha con el iPhone en vertical. Los sensores frontales cuadrados están
    /// montados en vertical; los demás, en horizontal. Solo la cámara frontal ultra gran angular declara
    /// la proporción dinámica que los distingue, aunque la gran angular use el mismo sensor.
    var portraitAngle: CGFloat { position == .front && Self.hasSquareFrontSensor ? 0 : 90 }

    private static let hasSquareFrontSensor = AVCaptureDevice.default(.builtInUltraWideCamera, for: .video, position: .front)?
        .formats.contains { !$0.supportedDynamicAspectRatios.isEmpty } ?? false

    func withLock(_ change: (AVCaptureDevice) -> Void) {
        guard (try? lockForConfiguration()) != nil else { return }
        change(self)
        unlockForConfiguration()
    }

    func applyZoom(_ factor: Double) {
        withLock { $0.videoZoomFactor = min(max(factor, $0.minAvailableVideoZoomFactor), $0.maxAvailableVideoZoomFactor) }
    }

    func applyTorch(_ mode: TorchMode) {
        withLock { if $0.hasTorch, $0.isTorchModeSupported(mode) { $0.torchMode = mode } }
    }

    func applyExposureBias(_ bias: Float) {
        withLock { $0.setExposureTargetBias(min(max(bias, $0.minExposureTargetBias), $0.maxExposureTargetBias), completionHandler: nil) }
    }

    /// Enfoca y expone en un punto en coordenadas del dispositivo (0 a 1). Con `locked` mide una vez y conserva el valor.
    func applyFocus(at point: CGPoint, locked: Bool) {
        withLock {
            let focusMode: FocusMode = locked ? .autoFocus : .continuousAutoFocus
            if $0.isFocusPointOfInterestSupported { $0.focusPointOfInterest = point }
            if $0.isFocusModeSupported(focusMode) { $0.focusMode = focusMode }
            $0.setExposurePoint(point, locked: locked)
            $0.isSubjectAreaChangeMonitoringEnabled = !locked
        }
    }

    /// Requiere la configuración bloqueada con `withLock`.
    func setExposurePoint(_ point: CGPoint, locked: Bool) {
        let mode: ExposureMode = locked ? .autoExpose : .continuousAutoExposure
        if isExposurePointOfInterestSupported { exposurePointOfInterest = point }
        if isExposureModeSupported(mode) {
            exposureMode = mode
        } else if locked, isExposureModeSupported(.locked) {
            exposureMode = .locked
        }
    }

    /// Fija la duración de fotograma después del formato, que la reinicia.
    func setFormat(_ format: Format, colorSpace: AVCaptureColorSpace, fps: Int) throws {
        try lockForConfiguration()
        defer { unlockForConfiguration() }
        // Con los fps automáticos activos, asignar la duración de fotograma cierra la app.
        if isAutoVideoFrameRateEnabled { isAutoVideoFrameRateEnabled = false }
        activeFormat = format
        if format.isVideoHDRSupported {
            automaticallyAdjustsVideoHDREnabled = false
            isVideoHDREnabled = false
        }
        if format.supportedColorSpaces.contains(colorSpace) { activeColorSpace = colorSpace }
        let duration = CMTime(value: 1, timescale: CMTimeScale(fps))
        activeVideoMinFrameDuration = duration
        activeVideoMaxFrameDuration = duration
    }
}

nonisolated extension AVCaptureConnection {
    /// Gira la imagen. Con espejo, la cámara frontal se guarda igual que se ve en pantalla.
    func orient(_ angle: CGFloat, for device: AVCaptureDevice, mirrorFront: Bool) {
        if isVideoRotationAngleSupported(angle) { videoRotationAngle = angle }
        if isVideoMirroringSupported {
            automaticallyAdjustsVideoMirroring = false
            isVideoMirrored = mirrorFront && device.position == .front
        }
    }
}

nonisolated extension AVCaptureSession {
    /// Zoom y exposición del botón Control de Cámara, más los controles propios del motor.
    /// Se rehacen porque cada control pertenece a una cámara.
    func installControls(for device: AVCaptureDevice, extra: [AVCaptureControl] = [], delegate: ControlsDelegate,
                         queue: DispatchSerialQueue, sink: AsyncStream<CaptureEvent>.Continuation) {
        guard supportsControls else { return }
        beginConfiguration()
        defer { commitConfiguration() }
        setControlsDelegate(delegate, queue: queue)
        controls.forEach(removeControl)
        let shared: [AVCaptureControl] = [
            AVCaptureSystemZoomSlider(device: device) { sink.yield(.zoomed(Double($0))) },
            AVCaptureSystemExposureBiasSlider(device: device) { sink.yield(.exposed($0)) },
        ]
        for control in shared + extra where canAddControl(control) { addControl(control) }
    }

    /// Avisa de errores de la sesión y de cambios en la escena. Patrón Observador.
    func observeProblems(_ sink: AsyncStream<CaptureEvent>.Continuation) -> [any NSObjectProtocol] {
        nonisolated(unsafe) weak let session = self
        return [NotificationCenter.default.addObserver(forName: Self.runtimeErrorNotification, object: self, queue: nil) { note in
            // Solo se reinicia sola si iOS reinició sus servicios; otro error se repetiría sin fin.
            let error = note.userInfo?[AVCaptureSessionErrorKey] as? AVError
            sink.yield(error?.code == .mediaServicesWereReset ? .sessionFailed : .sessionStopped)
        },
        NotificationCenter.default.addObserver(forName: AVCaptureDevice.subjectAreaDidChangeNotification, object: nil, queue: nil) { _ in
            if session?.isRunning == true { sink.yield(.subjectChanged) }
        }]
    }
}

/// iOS solo activa los controles de la sesión si existe un delegado.
nonisolated final class ControlsDelegate: NSObject, AVCaptureSessionControlsDelegate, Sendable {
    func sessionControlsDidBecomeActive(_ session: AVCaptureSession) {}
    func sessionControlsWillEnterFullscreenAppearance(_ session: AVCaptureSession) {}
    func sessionControlsWillExitFullscreenAppearance(_ session: AVCaptureSession) {}
    func sessionControlsDidBecomeInactive(_ session: AVCaptureSession) {}
}
