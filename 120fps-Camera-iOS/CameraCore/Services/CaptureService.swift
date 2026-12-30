import AVFoundation

nonisolated struct CaptureError: LocalizedError {
    let errorDescription: String?
    init(_ description: String) { errorDescription = description }
}

/// Marca QuickTime que pide reproducir a velocidad normal un video de alta frecuencia.
nonisolated enum RecordingMetadata {
    static func items(fps: Int, isSlow: Bool = false) -> [AVMetadataItem] {
        guard fps > 60, !isSlow else { return [] }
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
    private let timelapse = TimelapseRecorder()
    private var comfortObservation: NSKeyValueObservation?
    /// Se crea de nuevo en cada configuración: sus opciones de FOTO no deben llegar a VIDEO.
    private var photoOutput = AVCapturePhotoOutput()
    /// CINE exige esta salida para detectar y seguir a los sujetos.
    private let metadataOutput = AVCaptureMetadataOutput()
    private var videoInput: AVCaptureDeviceInput?
    /// Ajustes con los que está configurada la sesión; sin valor si hay que rehacerla.
    private var applied: CameraConfiguration?
    private var framingObservation: NSKeyValueObservation?
    private var mode: CaptureMode { applied?.mode ?? .video }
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
        if session.isRunning, let applied, applied.session == requested.session {
            self.applied = requested
            applyFraming(requested)
            return (requested, nil)
        }
        applied = nil
        stopFraming()
        comfortObservation = nil
        // El video espacial impide cambiar la duración de fotograma mientras está activo.
        if movieOutput.isSpatialVideoCaptureEnabled { movieOutput.isSpatialVideoCaptureEnabled = false }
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

        if configuration.isTimelapse {
            if let connection = timelapse.output.connection(with: .video) { stabilize(connection, camera.format, configuration) }
        } else if let connection = movieOutput.connection(with: .video) {
            let codec: AVVideoCodecType = configuration.codec == .h264 ? .h264 : .hevc
            if !configuration.isSpatial, movieOutput.availableVideoCodecTypes.contains(codec) {
                movieOutput.setOutputSettings([AVVideoCodecKey: codec], for: connection)
            }
            stabilize(connection, camera.format, configuration)
        }
        if configuration.isSpatial { try enableSpatial(camera.device) }
        use(camera.device, configuration)
        return (configuration, notice)
    }

    /// Usa la primera estabilización que admite el formato.
    private func stabilize(_ connection: AVCaptureConnection, _ format: AVCaptureDevice.Format, _ configuration: CameraConfiguration) {
        let wanted: AVCaptureVideoStabilizationMode = configuration.isSpatial ? .cinematic
            : configuration.action || configuration.mode == .cine ? .cinematicExtendedEnhanced : .standard
        connection.preferredVideoStabilizationMode = [wanted, .standard].first(where: format.isVideoStabilizationModeSupported) ?? .off
    }

    /// Requiere el formato, los fps y la estabilización ya asignados. Después no se tocan el zoom ni los fps: iOS los controla.
    private func enableSpatial(_ device: AVCaptureDevice) throws {
        guard movieOutput.isSpatialVideoCaptureSupported else { throw CaptureError("El video espacial no está disponible en este iPhone.") }
        movieOutput.isSpatialVideoCaptureEnabled = true
        comfortObservation = device.observe(\.spatialCaptureDiscomfortReasons, options: [.initial, .new]) { [eventSink] device, _ in
            let reasons = device.spatialCaptureDiscomfortReasons
            if reasons.contains(.subjectTooClose) { eventSink.yield(.hint("Aléjate del sujeto.")) } else if reasons.contains(.notEnoughLight) {
                eventSink.yield(.hint("Hay poca luz para video espacial."))
            }
        }
    }

    private func use(_ device: AVCaptureDevice, _ configuration: CameraConfiguration) {
        self.device = device
        applied = configuration
        pressureObservation = device.observe(\.systemPressureState, options: [.initial, .new]) { [eventSink] device, _ in
            eventSink.yield(.pressure(ThermalPolicy(device.systemPressureState.level)))
        }
    }

    /// Modo FOTO: sin salida de video, con el formato de fotos que elige iOS. Solo Live usa el micrófono.
    private func configurePhoto(_ configuration: CameraConfiguration) throws {
        guard let device = Self.photoDevice(for: configuration) else { throw CaptureError("No se puede usar la cámara.") }
        try replaceInputs(with: device, configuration)
        // iOS elige el formato de fotos al confirmar la configuración; antes solo se ven los tamaños del anterior.
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        if configuration.portrait {
            guard photoOutput.isDepthDataDeliverySupported else { throw CaptureError("Retrato no está disponible en este iPhone.") }
            // La cámara trasera mide profundidad desde 1×, que es su factor 2.
            if configuration.usesDualLens { device.applyZoom(2) }
        }
        photoOutput.prepare(for: configuration, format: device.activeFormat)
        if device.primaryConstituentDeviceSwitchingBehavior != .unsupported {
            // Macro es el cambio automático al ultra gran angular; sin ella, el lente solo cambia con el zoom.
            device.withLock {
                $0.setPrimaryConstituentDeviceSwitchingBehavior(configuration.macro ? .auto : .restricted,
                                                                restrictedSwitchingBehaviorConditions: configuration.macro ? [] : .videoZoomChanged)
            }
        }
        session.installControls(for: device, delegate: controlsDelegate, queue: queue, sink: eventSink)
        use(device, configuration)
        applyFraming(configuration)
    }

    private static func photoDevice(for configuration: CameraConfiguration) -> AVCaptureDevice? {
        let position: AVCaptureDevice.Position = configuration.isFront ? .front : .back
        let wanted: AVCaptureDevice.DeviceType = configuration.isFront
            ? (configuration.portrait ? .builtInTrueDepthCamera : .builtInUltraWideCamera)
            : configuration.usesDualLens ? .builtInDualWideCamera
            : configuration.ultraWide ? .builtInUltraWideCamera : .builtInWideAngleCamera
        return AVCaptureDevice.default(wanted, for: .video, position: position)
            ?? AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: position)
    }

    private func replaceInputs(with device: AVCaptureDevice, _ configuration: CameraConfiguration) throws {
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        session.inputs.forEach(session.removeInput)
        session.outputs.forEach(session.removeOutput)
        let input = try AVCaptureDeviceInput(device: device)
        guard session.canAddInput(input) else { throw CaptureError("No se puede usar la cámara.") }
        session.addInput(input)
        videoInput = input
        if configuration.live { addMicrophone() }
        session.automaticallyConfiguresCaptureDeviceForWideColor = true
        session.sessionPreset = .photo
        try addPhotoOutput(quality: .quality)
    }

    private func addPhotoOutput(quality: AVCapturePhotoOutput.QualityPrioritization) throws {
        session.removeOutput(photoOutput)
        photoOutput = AVCapturePhotoOutput()
        guard session.canAddOutput(photoOutput) else { throw CaptureError("La foto no está disponible.") }
        session.addOutput(photoOutput)
        photoOutput.maxPhotoQualityPrioritization = quality
    }

    // MARK: - Encuadre de la cámara frontal

    /// VERTICAL y HORIZONTAL son fijos; AUTO sigue la recomendación de iOS según las personas en cuadro. Patrón Observador.
    private func applyFraming(_ configuration: CameraConfiguration) {
        stopFraming()
        guard configuration.mode == .photo, let device, !device.activeFormat.supportedDynamicAspectRatios.isEmpty else { return }
        guard configuration.framing == .auto, let monitor = device.smartFramingMonitor else {
            device.setLandscapeFrame(configuration.framing == .landscape)
            return
        }
        monitor.enabledFramings = monitor.supportedFramings
        framingObservation = monitor.observe(\.recommendedFraming, options: [.initial, .new]) { [eventSink] monitor, _ in
            guard let framing = monitor.recommendedFraming else { return }
            let isLandscape = framing.aspectRatio == .ratio3x4
            device.setLandscapeFrame(isLandscape)
            eventSink.yield(.framed(isLandscape: isLandscape, zoom: Double(framing.zoomFactor)))
        }
        try? monitor.startMonitoring()
    }

    private func stopFraming() {
        guard framingObservation != nil else { return }
        framingObservation = nil
        device?.smartFramingMonitor?.stopMonitoring()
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
        if configuration.isTimelapse {
            try addTimelapseOutput()
        } else {
            session.removeOutput(timelapse.output)
            addMicrophone()
        }
        if !configuration.isTimelapse, !session.outputs.contains(movieOutput) {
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

    private func addTimelapseOutput() throws {
        session.removeOutput(movieOutput)
        guard !session.outputs.contains(timelapse.output) else { return }
        guard session.canAddOutput(timelapse.output) else { throw CaptureError("No se puede grabar video.") }
        timelapse.output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange]
        timelapse.output.setSampleBufferDelegate(timelapse, queue: queue)
        session.addOutput(timelapse.output)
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
        // Los demás tipos de video tienen fps fijos.
        let isFixed = configuration.mode == .video && configuration.kind != .normal
        let rates = isFixed ? [] : CameraConfiguration.frameRates.filter { fps in
            var candidate = configuration
            candidate.fps = fps
            return FormatSelector.best(for: candidate, in: descriptors) != nil
        }
        guard !rates.isEmpty else {
            frameRatePicker = nil
            return session.installControls(for: device, delegate: controlsDelegate, queue: queue, sink: eventSink)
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
        if observers.isEmpty {
            observers = session.observeProblems(eventSink)
            // El time-lapse no usa la salida de video de iOS, que cierra sola el archivo al interrumpirse.
            for name in [AVCaptureSession.wasInterruptedNotification, AVCaptureSession.runtimeErrorNotification] {
                observers.append(NotificationCenter.default.addObserver(forName: name, object: session, queue: nil) { [weak self] _ in
                    Task { await self?.endTimelapse(notice: "La grabación se interrumpió.") }
                })
            }
        }
        if !session.isRunning { session.startRunning() }
    }

    func stop() { if session.isRunning { session.stopRunning() } }

    // MARK: - Grabación

    /// Devuelve el archivo cuando la grabación termina, sea por el usuario o por el sistema.
    func record(to url: URL, fps: Int) async throws -> RecordingEnd {
        let turn = await Horizon.shared.turn
        if applied?.isTimelapse == true { return try await recordTimelapse(to: url, turn) }
        guard session.isRunning, let connection = movieOutput.connection(with: .video), connection.isActive else {
            throw CaptureError("La cámara no está lista.")
        }
        orient(connection, turn)
        if let photo = photoOutput.connection(with: .video) { orient(photo, turn) }
        movieOutput.metadata = RecordingMetadata.items(fps: fps, isSlow: applied?.kind == .slow)
        // Los fps no cambian durante una grabación.
        frameRatePicker?.isEnabled = false
        defer { frameRatePicker?.isEnabled = true }
        return try await withCheckedThrowingContinuation { continuation in
            let delegate = RecordingDelegate(continuation)
            self.delegate = delegate
            movieOutput.startRecording(to: url, recordingDelegate: delegate)
        }
    }

    private func recordTimelapse(to url: URL, _ turn: DeviceTurn) async throws -> RecordingEnd {
        guard session.isRunning, !timelapse.isRecording, let applied, let connection = timelapse.output.connection(with: .video), connection.isActive else {
            throw CaptureError("La cámara no está lista.")
        }
        guard url.hasSpaceToRecord else { throw CaptureError("No hay espacio suficiente para grabar.") }
        orient(connection, turn)
        if let photo = photoOutput.connection(with: .video) { orient(photo, turn) }
        // Los fotogramas ya en camino conservan el giro anterior.
        try? await Task.sleep(for: .milliseconds(300))
        guard let settings = timelapse.output.recommendedVideoSettings(forVideoCodecType: .hevc, assetWriterOutputFileType: .mov) else {
            throw CaptureError("No se puede grabar video.")
        }
        return try await withCheckedThrowingContinuation {
            timelapse.start(url: url, speed: applied.timelapseSpeed, settings: settings, $0)
        }
    }

    private func endTimelapse(notice: String?) { timelapse.end(notice: notice) }
    private var now: CMTime { (session.synchronizationClock ?? CMClockGetHostTimeClock()).time }

    private func orient(_ connection: AVCaptureConnection, _ turn: DeviceTurn) {
        guard let device else { return }
        connection.orient(turn.captureAngle(portrait: device.portraitAngle, isFront: device.position == .front), for: device)
    }

    /// Al grabar video va sin sonido de obturador, para que no quede en el audio.
    func takePhoto(burst: Bool) async throws -> PhotoCapture {
        let turn = await Horizon.shared.turn
        guard photoDelegate == nil, var applied, let connection = photoOutput.connection(with: .video), connection.isActive else {
            throw CaptureError("La foto no está disponible.")
        }
        let settings: AVCapturePhotoSettings
        if applied.mode == .photo {
            settings = photoOutput.settings(for: applied, flash: device?.position == .back ? flash : .off)
            if burst, let device {
                settings.makeFast(device.activeFormat)
                (applied.live, applied.portrait, applied.photoSize) = (false, false, .mp12)
            }
            orient(connection, turn)
        } else {
            settings = AVCapturePhotoSettings()
            settings.photoQualityPrioritization = photoOutput.maxPhotoQualityPrioritization
            if photoOutput.isShutterSoundSuppressionSupported { settings.isShutterSoundSuppressionEnabled = true }
        }
        defer { photoDelegate = nil }
        let photo = try await withCheckedThrowingContinuation { continuation in
            let delegate = PhotoDelegate(continuation)
            photoDelegate = delegate
            photoOutput.capturePhoto(with: settings, delegate: delegate)
        }
        guard applied.mode == .photo else { return photo }
        // Fuera de la cola de captura, para no retrasar la cámara.
        return await Task.detached { [applied] in PhotoProcessor.finish(photo, applied) }.value
    }

    func finishRecording() { if applied?.isTimelapse == true { endTimelapse(notice: nil) } else { movieOutput.stopRecording() } }
    func pause() { if timelapse.isRecording { timelapse.pause(at: now) } else { movieOutput.pauseRecording() } }
    func resume() { if timelapse.isRecording { timelapse.resume(at: now) } else { movieOutput.resumeRecording() } }
    func recordedSeconds() -> Double {
        if applied?.isTimelapse == true { return timelapse.isRecording ? timelapse.seconds : 0 }
        let seconds = movieOutput.recordedDuration.seconds
        return seconds.isFinite ? seconds : 0
    }

    // MARK: - Controles del dispositivo

    /// El video espacial fija su propio zoom.
    func setZoom(_ factor: Double) { if !movieOutput.isSpatialVideoCaptureEnabled { device?.applyZoom(factor) } }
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
