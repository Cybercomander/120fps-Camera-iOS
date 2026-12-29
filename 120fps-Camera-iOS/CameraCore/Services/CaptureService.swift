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
    /// CINE exige esta salida para detectar y seguir a los sujetos.
    private let metadataOutput = AVCaptureMetadataOutput()
    private var videoInput: AVCaptureDeviceInput?
    private var mode = CaptureMode.video
    private var flash = AVCaptureDevice.FlashMode.off
    private var photoDelegate: PhotoDelegate?
    private var device: AVCaptureDevice?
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
        deviceTypes: [.builtInWideAngleCamera, .builtInUltraWideCamera, .builtInDualWideCamera], mediaType: .video, position: .unspecified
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
        if requested.mode == .photo {
            try configurePhoto(requested)
            return (requested, nil)
        }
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
            let stabilization: AVCaptureVideoStabilizationMode =
                configuration.action || configuration.mode == .cine ? .cinematicExtendedEnhanced : .standard
            connection.preferredVideoStabilizationMode = camera.format.isVideoStabilizationModeSupported(stabilization) ? stabilization : .off
        }
        use(camera.device, mode: configuration.mode)
        return (configuration, notice)
    }

    private func use(_ device: AVCaptureDevice, mode: CaptureMode) {
        self.device = device
        self.mode = mode
        pressureObservation = device.observe(\.systemPressureState, options: [.initial, .new]) { [eventSink] device, _ in
            eventSink.yield(.pressure(ThermalPolicy(device.systemPressureState.level)))
        }
    }

    /// Modo FOTO: sin micrófono ni salida de video, con el formato de fotos que elige iOS.
    private func configurePhoto(_ configuration: CameraConfiguration) throws {
        let lens: AVCaptureDevice.DeviceType = configuration.ultraWide && !configuration.isFront ? .builtInUltraWideCamera : .builtInWideAngleCamera
        guard let device = AVCaptureDevice.default(lens, for: .video, position: configuration.isFront ? .front : .back) else {
            throw CaptureError("No se puede usar la cámara.")
        }
        try replaceInputs(with: device)
        // iOS elige el formato de fotos al confirmar la configuración; antes solo se ven los tamaños del anterior.
        // Hasta 24 megapixeles (12 en el iPhone 17); 48 haría cada foto mucho más lenta y pesada.
        if let size = device.activeFormat.supportedMaxPhotoDimensions
            .filter({ Int($0.width) * Int($0.height) <= 25_000_000 }).max(by: { $0.width < $1.width }) {
            photoOutput.maxPhotoDimensions = size
        }
        session.installControls(for: device, delegate: controlsDelegate, queue: queue, sink: eventSink)
        use(device, mode: .photo)
    }

    private func replaceInputs(with device: AVCaptureDevice) throws {
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        session.inputs.forEach(session.removeInput)
        session.removeOutput(movieOutput)
        session.removeOutput(metadataOutput)
        let input = try AVCaptureDeviceInput(device: device)
        guard session.canAddInput(input) else { throw CaptureError("No se puede usar la cámara.") }
        session.addInput(input)
        videoInput = input
        session.automaticallyConfiguresCaptureDeviceForWideColor = true
        session.sessionPreset = .photo
        try addPhotoOutput(quality: .quality)
    }

    private func addPhotoOutput(quality: AVCapturePhotoOutput.QualityPrioritization) throws {
        if !session.outputs.contains(photoOutput) {
            guard session.canAddOutput(photoOutput) else { throw CaptureError("La foto no está disponible.") }
            session.addOutput(photoOutput)
        }
        photoOutput.maxPhotoQualityPrioritization = quality
    }

    private func configure(_ camera: Camera, _ configuration: CameraConfiguration) throws {
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        session.inputs.forEach(session.removeInput)
        session.removeOutput(metadataOutput)
        session.sessionPreset = .inputPriority
        session.automaticallyConfiguresCaptureDeviceForWideColor = false

        let video = try AVCaptureDeviceInput(device: camera.device)
        guard session.canAddInput(video) else { throw CaptureError("No se puede usar la cámara.") }
        session.addInput(video)
        videoInput = video
        addMicrophone()
        if !session.outputs.contains(movieOutput) {
            guard session.canAddOutput(movieOutput) else { throw CaptureError("No se puede grabar video.") }
            session.addOutput(movieOutput)
            movieOutput.minFreeDiskSpaceLimit = 500_000_000
            // Fragmentos cortos: si la app se cierra, solo se pierden los últimos segundos.
            movieOutput.movieFragmentInterval = CMTime(value: 2, timescale: 1)
        }
        try? addPhotoOutput(quality: .speed) // Sin salida de foto, el video se graba igual.

        try camera.device.setFormat(camera.format, colorSpace: configuration.hdr ? .HLG_BT2020 : .sRGB, fps: configuration.fps)
        if configuration.mode == .cine { try enableCinematic(video, aperture: configuration.aperture) }
    }

    /// Requiere el formato ya asignado. El efecto se activa dentro de la configuración para no interrumpir la vista previa.
    private func enableCinematic(_ input: AVCaptureDeviceInput, aperture: Float?) throws {
        guard input.isCinematicVideoCaptureSupported, session.canAddOutput(metadataOutput) else {
            throw CaptureError("CINE no está disponible en este iPhone.")
        }
        input.isCinematicVideoCaptureEnabled = true
        session.addOutput(metadataOutput)
        metadataOutput.metadataObjectTypes = metadataOutput.requiredMetadataObjectTypesForCinematicVideoCapture
        if let aperture { apply(aperture: aperture, to: input) }
    }

    private func apply(aperture: Float, to input: AVCaptureDeviceInput) {
        let format = input.device.activeFormat
        guard input.isCinematicVideoCaptureEnabled, format.minSimulatedAperture > 0, !movieOutput.isRecording else { return }
        input.simulatedAperture = min(max(aperture, format.minSimulatedAperture), format.maxSimulatedAperture)
    }

    func setAperture(_ aperture: Float) { if let videoInput { apply(aperture: aperture, to: videoInput) } }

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
        let turn = await Horizon.shared.turn
        guard session.isRunning, let connection = movieOutput.connection(with: .video), connection.isActive else {
            throw CaptureError("La cámara no está lista.")
        }
        if let angle = captureAngle(turn), connection.isVideoRotationAngleSupported(angle) {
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

    private func captureAngle(_ turn: DeviceTurn) -> CGFloat? {
        device.map { turn.captureAngle(portrait: $0.portraitAngle, isFront: $0.position == .front) }
    }

    /// Al grabar video va sin sonido de obturador, para que no quede en el audio.
    func takePhoto() async throws -> Data {
        let turn = await Horizon.shared.turn
        guard photoDelegate == nil, let connection = photoOutput.connection(with: .video), connection.isActive else {
            throw CaptureError("La foto no está disponible.")
        }
        let isPhotoMode = mode == .photo
        let settings = isPhotoMode && photoOutput.availablePhotoCodecTypes.contains(.hevc)
            ? AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.hevc]) : AVCapturePhotoSettings()
        settings.photoQualityPrioritization = photoOutput.maxPhotoQualityPrioritization
        if isPhotoMode {
            settings.maxPhotoDimensions = photoOutput.maxPhotoDimensions
            if device?.position == .back, photoOutput.supportedFlashModes.contains(flash) { settings.flashMode = flash }
            if let angle = captureAngle(turn), connection.isVideoRotationAngleSupported(angle) {
                connection.videoRotationAngle = angle
            }
        } else if photoOutput.isShutterSoundSuppressionSupported { settings.isShutterSoundSuppressionEnabled = true }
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
    /// En FOTO el flash se dispara con cada toma; en los demás modos la luz queda encendida.
    func setTorch(_ mode: AVCaptureDevice.TorchMode) {
        flash = switch mode { case .on: .on case .auto: .auto default: .off }
        device?.applyTorch(self.mode == .photo ? .off : mode)
    }

    func setExposureBias(_ bias: Float) { device?.applyExposureBias(bias) }
    /// En CINE, cambiar `focusMode` lanza una excepción que cierra la app: se pide seguir al sujeto del punto.
    func focus(at point: CGPoint, locked: Bool) {
        guard mode == .cine else {
            device?.applyFocus(at: point, locked: locked)
            return
        }
        device?.withLock {
            $0.setCinematicVideoTrackingFocus(at: point, focusMode: locked ? .strong : .weak)
            $0.setExposurePoint(point, locked: false)
        }
    }
}
