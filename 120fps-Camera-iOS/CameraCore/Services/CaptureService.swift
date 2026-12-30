import AVFoundation
import CoreLocation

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

    /// Velocidad para revisar un clip: el de alta frecuencia sin la marca es cámara lenta y se ve a 30 fps, como en Fotos.
    static func playbackRate(of url: URL) async -> Float {
        let asset = AVURLAsset(url: url)
        guard let track = try? await asset.loadTracks(withMediaType: .video).first, let fps = try? await track.load(.nominalFrameRate), fps > 100,
              let items = try? await asset.loadMetadata(for: .quickTimeMetadata),
              !items.contains(where: { $0.identifier == .quickTimeMetadataFullFrameRatePlaybackIntent }) else { return 1 }
        return 30 / ((fps / 120).rounded() * 120)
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
    private var smudgeObservation: NSKeyValueObservation?
    private let metadataDelegate: MetadataDelegate
    /// Se crea de nuevo en cada configuración: sus opciones de FOTO no deben llegar a VIDEO.
    private var photoOutput = AVCapturePhotoOutput()
    /// CINE exige esta salida para detectar y seguir a los sujetos; FOTO la usa para leer códigos QR.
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

    init() {
        (events, eventSink) = AsyncStream.makeStream()
        metadataDelegate = MetadataDelegate(sink: eventSink)
    }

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
        (comfortObservation, smudgeObservation) = (nil, nil)
        eventSink.yield(.subjects([]))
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
            : configuration.action || configuration.mode == .cine ? .cinematicExtendedEnhanced
            : configuration.enhancedStabilization ? .cinematic : .standard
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
        watchSmudges(device, configuration)
        pressureObservation = device.observe(\.systemPressureState, options: [.initial, .new]) { [eventSink] device, _ in
            eventSink.yield(.pressure(ThermalPolicy(device.systemPressureState.level)))
        }
    }

    /// iOS revisa el lente una vez por minuto, solo en los formatos que lo admiten.
    private func watchSmudges(_ device: AVCaptureDevice, _ configuration: CameraConfiguration) {
        guard device.activeFormat.isCameraLensSmudgeDetectionSupported else { return }
        device.withLock { $0.setCameraLensSmudgeDetectionEnabled(configuration.smudgeHints, detectionInterval: CMTime(value: 60, timescale: 1)) }
        guard configuration.smudgeHints else { return }
        smudgeObservation = device.observe(\.cameraLensSmudgeDetectionStatus, options: [.new]) { [eventSink] device, _ in
            if device.cameraLensSmudgeDetectionStatus == .smudged { eventSink.yield(.lensIsDirty) }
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
        if configuration.live { addMicrophone(configuration) }
        session.automaticallyConfiguresCaptureDeviceForWideColor = true
        session.sessionPreset = .photo
        try addPhotoOutput(quality: .quality)
        if configuration.scansQR, session.canAddOutput(metadataOutput) {
            session.addOutput(metadataOutput)
            metadataOutput.setMetadataObjectsDelegate(metadataDelegate, queue: queue)
            metadataOutput.metadataObjectTypes = metadataOutput.availableMetadataObjectTypes.filter { $0 == .qr }
        }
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
        // El aviso llega en otro hilo; `setLandscapeFrame` bloquea el dispositivo antes de cambiarlo.
        nonisolated(unsafe) let camera = device
        framingObservation = monitor.observe(\.recommendedFraming, options: [.initial, .new]) { [eventSink] monitor, _ in
            guard let framing = monitor.recommendedFraming else { return }
            let isLandscape = framing.aspectRatio == .ratio3x4
            camera.setLandscapeFrame(isLandscape)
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
            addMicrophone(configuration)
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
        // Después de fijar los fps: a partir de aquí los controla iOS.
        if configuration.variesFrameRate, camera.format.isAutoVideoFrameRateSupported {
            camera.device.withLock { $0.isAutoVideoFrameRateEnabled = true }
        }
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
        metadataOutput.setMetadataObjectsDelegate(metadataDelegate, queue: queue)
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

    /// Sonido elegido, o el siguiente que admita el micrófono. En mono, iOS no ofrece reducción de viento ni zoom de audio.
    private func addMicrophone(_ configuration: CameraConfiguration) {
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized,
              let microphone = AVCaptureDevice.default(for: .audio),
              let audio = try? AVCaptureDeviceInput(device: microphone), session.canAddInput(audio) else { return }
        session.addInput(audio)
        let modes: [AVCaptureMultichannelAudioMode] = switch configuration.audio {
        case .spatial: [.firstOrderAmbisonics, .stereo]
        case .stereo: [.stereo]
        case .mono: []
        }
        guard let mode = modes.first(where: audio.isMultichannelAudioModeSupported) else { return }
        audio.multichannelAudioMode = mode
        if audio.isWindNoiseRemovalSupported { audio.isWindNoiseRemovalEnabled = configuration.windReduction }
        if audio.isAudioZoomSupported { audio.isAudioZoomEnabled = configuration.audioZoom }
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
        let place = applied?.location == true ? await LocationProvider.shared.current : nil
        let metadata = place.map { [$0.movieMetadata] } ?? []
        if applied?.lockWhiteBalance == true { setWhiteBalance(.locked) }
        defer { setWhiteBalance(.continuousAutoWhiteBalance) }
        if applied?.isTimelapse == true { return try await recordTimelapse(to: url, turn, metadata) }
        guard session.isRunning, let connection = movieOutput.connection(with: .video), connection.isActive else {
            throw CaptureError("La cámara no está lista.")
        }
        orient(connection, turn)
        if let photo = photoOutput.connection(with: .video) { orient(photo, turn) }
        movieOutput.metadata = RecordingMetadata.items(fps: fps, isSlow: applied?.kind == .slow) + metadata
        // Los fps no cambian durante una grabación.
        frameRatePicker?.isEnabled = false
        defer { frameRatePicker?.isEnabled = true }
        return try await withCheckedThrowingContinuation { continuation in
            let delegate = RecordingDelegate(continuation)
            self.delegate = delegate
            movieOutput.startRecording(to: url, recordingDelegate: delegate)
        }
    }

    private func recordTimelapse(to url: URL, _ turn: DeviceTurn, _ metadata: [AVMetadataItem]) async throws -> RecordingEnd {
        guard session.isRunning, !timelapse.isRecording, let applied, let connection = timelapse.output.connection(with: .video), connection.isActive else {
            throw CaptureError("La cámara no está lista.")
        }
        guard url.hasSpaceToRecord else { throw CaptureError("No hay espacio suficiente para grabar.") }
        orient(connection, turn)
        if let photo = photoOutput.connection(with: .video) { orient(photo, turn) }
        guard let settings = timelapse.output.recommendedVideoSettings(forVideoCodecType: .hevc, assetWriterOutputFileType: .mov) else {
            throw CaptureError("No se puede grabar video.")
        }
        // Los fotogramas ya en camino conservan el giro anterior: se descartan los primeros 0.3 s.
        let begin = now + CMTime(value: 3, timescale: 10)
        return try await withCheckedThrowingContinuation {
            timelapse.start(url: url, speed: applied.timelapseSpeed, settings: settings, metadata: metadata, from: begin, $0)
        }
    }

    private func setWhiteBalance(_ mode: AVCaptureDevice.WhiteBalanceMode) {
        device?.withLock { if $0.isWhiteBalanceModeSupported(mode), $0.whiteBalanceMode != mode { $0.whiteBalanceMode = mode } }
    }

    private func endTimelapse(notice: String?) { timelapse.end(notice: notice) }
    private var now: CMTime { (session.synchronizationClock ?? CMClockGetHostTimeClock()).time }

    private func orient(_ connection: AVCaptureConnection, _ turn: DeviceTurn) {
        guard let device else { return }
        connection.orient(turn.captureAngle(portrait: device.portraitAngle, isFront: device.position == .front), for: device,
                          mirrorFront: applied?.mirrorFront ?? true)
    }

    /// Al grabar video va sin sonido de obturador, para que no quede en el audio.
    func takePhoto(burst: Bool) async throws -> PhotoCapture {
        let turn = await Horizon.shared.turn
        let place = applied?.location == true ? await LocationProvider.shared.current : nil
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
        if let place { settings.metadata = place.photoMetadata }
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
            // Bloquear fija la distancia; sin bloqueo sigue al sujeto del punto.
            if locked { $0.setCinematicVideoFixedFocus(at: point, focusMode: .strong) } else { $0.setCinematicVideoTrackingFocus(at: point, focusMode: .weak) }
            $0.setExposurePoint(point, locked: false)
        }
    }

    /// Sigue a un sujeto detectado en CINE hasta que salga del cuadro.
    func track(_ id: Int) {
        guard mode == .cine else { return }
        device?.withLock { $0.setCinematicVideoTrackingFocus(detectedObjectID: id, focusMode: .strong) }
    }
}
