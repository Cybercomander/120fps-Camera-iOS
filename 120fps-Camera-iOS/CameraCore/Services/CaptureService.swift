import AVFoundation

nonisolated struct CaptureError: LocalizedError {
    let errorDescription: String?
    init(_ description: String) { errorDescription = description }
}

/// Marca QuickTime que pide reproducir a velocidad normal un video de alta frecuencia.
nonisolated enum RecordingMetadata {
    static func items(fps: Int) -> [AVMetadataItem] {
        guard fps > 60 else { return [] }
        let item = AVMutableMetadataItem()
        item.identifier = .quickTimeMetadataFullFrameRatePlaybackIntent
        item.value = NSNumber(value: UInt8(1))
        item.dataType = kCMMetadataBaseDataType_UInt8 as String
        return [item]
    }
}

/// Motor de una cámara, en su propia cola serial.
actor CaptureService: CameraEngine {
    private let queue = DispatchSerialQueue(label: "camera.capture")
    nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }

    nonisolated(unsafe) let session = AVCaptureSession()
    private let movieOutput = AVCaptureMovieFileOutput()
    private let photoOutput = AVCapturePhotoOutput()
    private var photoDelegate: PhotoDelegate?
    private var device: AVCaptureDevice?
    private var rotation: AVCaptureDevice.RotationCoordinator?
    private var delegate: RecordingDelegate?
    private var pressureObservation: NSKeyValueObservation?
    private var observers: [any NSObjectProtocol] = []
    private var frameRatePicker: AVCaptureIndexPicker?
    private let controlsDelegate = ControlsDelegate()
    nonisolated let events: AsyncStream<CaptureEvent>
    /// Los motores comparten un solo canal de avisos.
    nonisolated let eventSink: AsyncStream<CaptureEvent>.Continuation

    init() { (events, eventSink) = AsyncStream.makeStream() }

    private struct Camera {
        let device: AVCaptureDevice
        let format: AVCaptureDevice.Format
        let descriptor: FormatDescriptor
    }

    private lazy var cameras: [Camera] = AVCaptureDevice.DiscoverySession(
        deviceTypes: [.builtInWideAngleCamera, .builtInUltraWideCamera], mediaType: .video, position: .unspecified
    ).devices.flatMap { device in
        device.formats.map {
            Camera(device: device, format: $0,
                   descriptor: FormatDescriptor($0, deviceType: device.deviceType, isFront: device.position == .front))
        }
    }

    func formats() -> [FormatDescriptor] { cameras.map(\.descriptor) }

    // MARK: - Configuración

    /// Orden obligatorio: entradas y salida, formato, color, duración de fotograma, códec y estabilización.
    func apply(_ requested: CameraConfiguration) throws -> (configuration: CameraConfiguration, notice: String?) {
        let descriptors = formats()
        let (configuration, notice) = FormatSelector.resolve(requested, in: descriptors)
        guard let wanted = FormatSelector.best(for: configuration, in: descriptors),
              let camera = cameras.first(where: { $0.descriptor == wanted }) else {
            throw CaptureError(notice ?? "Este ajuste no está disponible en este iPhone.")
        }
        try configure(camera, configuration)
        installControls(for: camera.device, configuration, descriptors)

        if let connection = movieOutput.connection(with: .video) {
            let codec: AVVideoCodecType = configuration.codec == .h264 ? .h264 : .hevc
            if movieOutput.availableVideoCodecTypes.contains(codec) {
                movieOutput.setOutputSettings([AVVideoCodecKey: codec], for: connection)
            }
            let mode: AVCaptureVideoStabilizationMode = configuration.action ? .cinematicExtendedEnhanced : .standard
            connection.preferredVideoStabilizationMode = camera.format.isVideoStabilizationModeSupported(mode) ? mode : .off
        }
        device = camera.device
        rotation = AVCaptureDevice.RotationCoordinator(device: camera.device, previewLayer: nil)
        pressureObservation = camera.device.observe(\.systemPressureState, options: [.initial, .new]) { [eventSink] device, _ in
            eventSink.yield(.pressure(ThermalPolicy(device.systemPressureState.level)))
        }
        return (configuration, notice)
    }

    private func configure(_ camera: Camera, _ configuration: CameraConfiguration) throws {
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        session.inputs.forEach(session.removeInput)
        session.sessionPreset = .inputPriority
        session.automaticallyConfiguresCaptureDeviceForWideColor = false

        let video = try AVCaptureDeviceInput(device: camera.device)
        guard session.canAddInput(video) else { throw CaptureError("No se puede usar la cámara.") }
        session.addInput(video)
        addMicrophone()
        if !session.outputs.contains(movieOutput) {
            guard session.canAddOutput(movieOutput) else { throw CaptureError("No se puede grabar video.") }
            session.addOutput(movieOutput)
            movieOutput.minFreeDiskSpaceLimit = 500_000_000
            // Fragmentos cortos: si la app se cierra, solo se pierden los últimos segundos.
            movieOutput.movieFragmentInterval = CMTime(value: 2, timescale: 1)
        }
        if !session.outputs.contains(photoOutput), session.canAddOutput(photoOutput) {
            session.addOutput(photoOutput)
            photoOutput.maxPhotoQualityPrioritization = .speed
        }

        try camera.device.setFormat(camera.format, colorSpace: configuration.hdr ? .HLG_BT2020 : .sRGB, fps: configuration.fps)
    }

    /// Agrega los fps a los controles del botón Control de Cámara.
    private func installControls(for device: AVCaptureDevice, _ configuration: CameraConfiguration, _ descriptors: [FormatDescriptor]) {
        let rates = CameraConfiguration.frameRates.filter { fps in
            var candidate = configuration
            candidate.fps = fps
            return FormatSelector.best(for: candidate, in: descriptors) != nil
        }
        let picker = AVCaptureIndexPicker("Cuadros por segundo", symbolName: "film", localizedIndexTitles: rates.map { "\($0) fps" })
        picker.selectedIndex = rates.firstIndex(of: configuration.fps) ?? 0
        picker.setActionQueue(queue) { [eventSink] index in eventSink.yield(.frameRate(rates[index])) }
        frameRatePicker = picker

        session.installControls(for: device, extra: [picker], delegate: controlsDelegate, queue: queue, sink: eventSink)
    }

    /// Audio espacial y reducción de viento cuando el micrófono los admite.
    private func addMicrophone() {
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized,
              let microphone = AVCaptureDevice.default(for: .audio),
              let audio = try? AVCaptureDeviceInput(device: microphone), session.canAddInput(audio) else { return }
        session.addInput(audio)
        if audio.isMultichannelAudioModeSupported(.firstOrderAmbisonics) {
            audio.multichannelAudioMode = .firstOrderAmbisonics
            if audio.isWindNoiseRemovalSupported { audio.isWindNoiseRemovalEnabled = true }
        }
    }

    func start() {
        if observers.isEmpty { observers = session.observeProblems(eventSink) }
        if !session.isRunning { session.startRunning() }
    }

    func stop() { if session.isRunning { session.stopRunning() } }

    // MARK: - Grabación

    /// Devuelve el archivo cuando la grabación termina, sea por el usuario o por el sistema.
    func record(to url: URL, fps: Int) async throws -> RecordingEnd {
        guard session.isRunning, let connection = movieOutput.connection(with: .video), connection.isActive else {
            throw CaptureError("La cámara no está lista.")
        }
        if let angle = rotation?.videoRotationAngleForHorizonLevelCapture, connection.isVideoRotationAngleSupported(angle) {
            connection.videoRotationAngle = angle
            if let photo = photoOutput.connection(with: .video), photo.isVideoRotationAngleSupported(angle) {
                photo.videoRotationAngle = angle
            }
        }
        movieOutput.metadata = RecordingMetadata.items(fps: fps)
        // Los fps no cambian durante una grabación.
        frameRatePicker?.isEnabled = false
        defer { frameRatePicker?.isEnabled = true }
        return try await withCheckedThrowingContinuation { continuation in
            let delegate = RecordingDelegate(continuation)
            self.delegate = delegate
            movieOutput.startRecording(to: url, recordingDelegate: delegate)
        }
    }

    /// Foto sin sonido de obturador, para que no quede grabado en el video.
    func takePhoto() async throws -> Data {
        guard photoDelegate == nil, let connection = photoOutput.connection(with: .video), connection.isActive else {
            throw CaptureError("La foto no está disponible.")
        }
        let settings = AVCapturePhotoSettings()
        settings.photoQualityPrioritization = .speed
        if photoOutput.isShutterSoundSuppressionSupported { settings.isShutterSoundSuppressionEnabled = true }
        defer { photoDelegate = nil }
        return try await withCheckedThrowingContinuation { continuation in
            let delegate = PhotoDelegate(continuation)
            photoDelegate = delegate
            photoOutput.capturePhoto(with: settings, delegate: delegate)
        }
    }

    func finishRecording() { movieOutput.stopRecording() }
    func pause() { movieOutput.pauseRecording() }
    func resume() { movieOutput.resumeRecording() }
    func recordedSeconds() -> Double {
        let seconds = movieOutput.recordedDuration.seconds
        return seconds.isFinite ? seconds : 0
    }

    // MARK: - Controles del dispositivo

    func setZoom(_ factor: Double) { device?.applyZoom(factor) }
    func setTorch(_ mode: AVCaptureDevice.TorchMode) { device?.applyTorch(mode) }
    func setExposureBias(_ bias: Float) { device?.applyExposureBias(bias) }
    func focus(at point: CGPoint, locked: Bool) { device?.applyFocus(at: point, locked: locked) }
}
