import AVFoundation
import CoreImage

/// Motor de captura dual: une la cámara trasera y la frontal en un solo video. Todo ocurre en su propia cola serial.
actor DualCaptureService: CameraEngine {
    private static let canvas = CGSize(width: 1080, height: 1920)
    private static let fps = 60
    private static let minimumFreeSpace = 500_000_000

    private let queue = DispatchSerialQueue(label: "camera.dual", qos: .userInteractive)
    nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }

    /// Una cámara con sus salidas.
    private struct Source {
        let device: AVCaptureDevice
        let video: AVCaptureVideoDataOutput
        let photo: AVCapturePhotoOutput
    }

    nonisolated(unsafe) let session = AVCaptureMultiCamSession()
    nonisolated(unsafe) let backLayer: AVCaptureVideoPreviewLayer
    nonisolated(unsafe) let frontLayer: AVCaptureVideoPreviewLayer
    private let eventSink: AsyncStream<CaptureEvent>.Continuation
    private let compositor = PiPCompositor()
    private let controlsDelegate = ControlsDelegate()
    private let audioOutput = AVCaptureAudioDataOutput()
    private var frames: FrameDelegate?
    private var back: Source?
    private var front: Source?
    private var rotation: AVCaptureDevice.RotationCoordinator?
    private var pressureObservations: [NSKeyValueObservation] = []
    private var observers: [any NSObjectProtocol] = []

    private var corner = PiPCorner.topLeading
    private var codec = AVVideoCodecType.h264
    private var latestFront: CVPixelBuffer?
    private var writer: MovieWriter?
    private var isLandscape = false
    private var framesUntilSpaceCheck = 0
    private var ending: CheckedContinuation<RecordingEnd, Error>?
    private var photoDelegates: [PhotoDelegate] = []

    init(eventSink: AsyncStream<CaptureEvent>.Continuation) {
        self.eventSink = eventSink
        backLayer = AVCaptureVideoPreviewLayer(sessionWithNoConnection: session)
        frontLayer = AVCaptureVideoPreviewLayer(sessionWithNoConnection: session)
    }

    static var isSupported: Bool { AVCaptureMultiCamSession.isMultiCamSupported }

    // MARK: - Configuración

    func apply(_ requested: CameraConfiguration) throws -> (configuration: CameraConfiguration, notice: String?) {
        guard Self.isSupported else { throw CaptureError("Este iPhone no puede usar dos cámaras a la vez.") }
        corner = requested.pipCorner
        codec = requested.codec == .h264 ? .h264 : .hevc
        let lens: AVCaptureDevice.DeviceType = requested.ultraWide ? .builtInUltraWideCamera : .builtInWideAngleCamera
        // Con la sesión detenida, el otro motor pudo cambiar el formato de las cámaras.
        if !session.isRunning || back?.device.deviceType != lens { try configure(lens: lens, requested) }
        return (requested, nil)
    }

    private func configure(lens: AVCaptureDevice.DeviceType, _ configuration: CameraConfiguration) throws {
        guard let backDevice = AVCaptureDevice.default(lens, for: .video, position: .back),
              let frontDevice = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front),
              let formats = Self.formats(for: configuration, back: backDevice, front: frontDevice) else {
            throw CaptureError("Captura dual no está disponible en este iPhone.")
        }
        (back, front, latestFront) = (nil, nil, nil)
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        session.connections.forEach(session.removeConnection)
        session.outputs.forEach(session.removeOutput)
        session.inputs.forEach(session.removeInput)

        let frames = FrameDelegate(service: self)
        self.frames = frames
        let newBack = try add(backDevice, format: formats.back, layer: backLayer, frames)
        let newFront = try add(frontDevice, format: formats.front, layer: frontLayer, frames)
        addMicrophone(frames)
        compositor.warmUp(size: Self.canvas)
        (back, front) = (newBack, newFront)

        rotation = AVCaptureDevice.RotationCoordinator(device: backDevice, previewLayer: nil)
        session.installControls(for: backDevice, delegate: controlsDelegate, queue: queue, sink: eventSink)
        // Cuenta la cámara más exigida: cualquiera de las dos puede detener la sesión.
        nonisolated(unsafe) let devices = [backDevice, frontDevice]
        pressureObservations = devices.map {
            $0.observe(\.systemPressureState, options: [.initial, .new]) { [eventSink] _, _ in
                let policies = devices.map { ThermalPolicy($0.systemPressureState.level) }
                eventSink.yield(.pressure(policies.contains(.stop) ? .stop : policies.contains(.warn) ? .warn : .normal))
            }
        }
    }

    private static func formats(for configuration: CameraConfiguration, back: AVCaptureDevice,
                                front: AVCaptureDevice) -> (back: AVCaptureDevice.Format, front: AVCaptureDevice.Format)? {
        func describe(_ device: AVCaptureDevice) -> [(format: AVCaptureDevice.Format, descriptor: FormatDescriptor)] {
            device.formats.map { ($0, FormatDescriptor($0, deviceType: device.deviceType, isFront: device.position == .front)) }
        }
        let backs = describe(back), fronts = describe(front)
        guard let pair = FormatSelector.dualPair(for: configuration, in: (backs + fronts).map(\.descriptor)),
              let backFormat = backs.first(where: { $0.descriptor == pair.back })?.format,
              let frontFormat = fronts.first(where: { $0.descriptor == pair.front })?.format else { return nil }
        return (backFormat, frontFormat)
    }

    /// Las conexiones son explícitas: con dos cámaras, las automáticas mezclarían entradas y salidas.
    private func add(_ device: AVCaptureDevice, format: AVCaptureDevice.Format, layer: AVCaptureVideoPreviewLayer,
                     _ frames: FrameDelegate) throws -> Source {
        let failure = CaptureError("No se pueden usar ambas cámaras.")
        let input = try AVCaptureDeviceInput(device: device)
        guard session.canAddInput(input) else { throw failure }
        session.addInputWithNoConnections(input)
        try device.setFormat(format, colorSpace: .sRGB, fps: Self.fps)
        guard let port = input.ports(for: .video, sourceDeviceType: device.deviceType, sourceDevicePosition: device.position).first else {
            throw failure
        }

        let video = AVCaptureVideoDataOutput(), photo = AVCapturePhotoOutput()
        video.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange]
        // Un retraso breve se recupera; descartar el fotograma dejaría un hueco en el video.
        video.alwaysDiscardsLateVideoFrames = false
        video.setSampleBufferDelegate(frames, queue: queue)
        for output in [video, photo] as [AVCaptureOutput] {
            guard session.canAddOutput(output) else { throw failure }
            session.addOutputWithNoConnections(output)
            let connection = AVCaptureConnection(inputPorts: [port], output: output)
            guard session.canAddConnection(connection) else { throw failure }
            session.addConnection(connection)
            Self.orient(connection, mirrored: device.position == .front)
            // El mismo modo en ambas cámaras, para que tengan el mismo retraso.
            if output === video, connection.isVideoStabilizationSupported { connection.preferredVideoStabilizationMode = .cinematic }
        }
        if let largest = format.supportedMaxPhotoDimensions.max(by: { $0.width < $1.width }) { photo.maxPhotoDimensions = largest }
        photo.maxPhotoQualityPrioritization = .speed

        let preview = AVCaptureConnection(inputPort: port, videoPreviewLayer: layer)
        guard session.canAddConnection(preview) else { throw failure }
        session.addConnection(preview)
        Self.orient(preview, mirrored: device.position == .front)
        return Source(device: device, video: video, photo: photo)
    }

    /// Entrega la imagen en vertical, como la pantalla; la frontal, en espejo.
    private static func orient(_ connection: AVCaptureConnection, mirrored: Bool) {
        if connection.isVideoRotationAngleSupported(90) { connection.videoRotationAngle = 90 }
        if connection.isVideoMirroringSupported {
            connection.automaticallyAdjustsVideoMirroring = false
            connection.isVideoMirrored = mirrored
        }
    }

    private func addMicrophone(_ frames: FrameDelegate) {
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized,
              let microphone = AVCaptureDevice.default(for: .audio),
              let input = try? AVCaptureDeviceInput(device: microphone), session.canAddInput(input), session.canAddOutput(audioOutput) else { return }
        session.addInput(input)
        if input.isMultichannelAudioModeSupported(.stereo) { input.multichannelAudioMode = .stereo }
        audioOutput.setSampleBufferDelegate(frames, queue: queue)
        session.addOutput(audioOutput)
    }

    func start() {
        if observers.isEmpty {
            observers = session.observeProblems(eventSink)
            // Sin cámara no llegan más fotogramas: el video se cierra con lo que ya tiene.
            for name in [AVCaptureSession.wasInterruptedNotification, AVCaptureSession.runtimeErrorNotification] {
                observers.append(NotificationCenter.default.addObserver(forName: name, object: session, queue: nil) { [weak self] _ in
                    Task { await self?.end(notice: "La grabación se interrumpió.") }
                })
            }
        }
        if !session.isRunning { session.startRunning() }
    }

    func stop() { if session.isRunning { session.stopRunning() } }

    // MARK: - Fotogramas

    /// La cámara trasera marca el ritmo: cada fotograma suyo se une con el último de la frontal,
    /// con un desfase máximo de un fotograma (16.7 ms).
    fileprivate func receive(_ sample: CMSampleBuffer, from output: AVCaptureOutput) {
        if output === audioOutput {
            writer?.append(audio: sample)
        } else if output === front?.video {
            latestFront = CMSampleBufferGetImageBuffer(sample)
        } else if output === back?.video, let writer, let image = CMSampleBufferGetImageBuffer(sample), let latestFront, let pool = writer.pool {
            var composed: CVPixelBuffer?
            guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &composed) == kCVReturnSuccess, let composed else { return }
            compositor.render(back: image, front: latestFront, corner: corner, isLandscape: isLandscape, into: composed)
            writer.append(composed, at: CMSampleBufferGetPresentationTimeStamp(sample))
            if writer.isComplete(at: CMSampleBufferGetPresentationTimeStamp(sample)) { return end(notice: nil) }
            checkWriter(writer)
        }
    }

    /// Una vez por segundo revisa el espacio libre.
    private func checkWriter(_ writer: MovieWriter) {
        if writer.error != nil { return end(notice: nil) }
        framesUntilSpaceCheck -= 1
        guard framesUntilSpaceCheck <= 0 else { return }
        framesUntilSpaceCheck = Self.fps
        if !Self.hasSpace(for: writer.url) { end(notice: "Poco espacio: la grabación se detuvo.") }
    }

    private static func hasSpace(for url: URL) -> Bool {
        // Una URL nueva evita el valor que conserva la anterior.
        let folder = URL(fileURLWithPath: url.deletingLastPathComponent().path)
        guard let free = try? folder.resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity else { return true }
        return free >= minimumFreeSpace
    }

    /// Reloj de las marcas de tiempo de ambas cámaras y del micrófono.
    private var now: CMTime { (session.synchronizationClock ?? CMClockGetHostTimeClock()).time }

    // MARK: - Grabación

    func record(to url: URL, fps: Int) async throws -> RecordingEnd {
        guard session.isRunning, let back, ending == nil else { throw CaptureError("La cámara no está lista.") }
        guard Self.hasSpace(for: url) else { throw CaptureError("No hay espacio suficiente para grabar.") }
        guard let settings = back.video.recommendedVideoSettings(forVideoCodecType: codec, assetWriterOutputFileType: .mov) else {
            throw CaptureError("No se puede grabar video.")
        }
        // El cuadro ya está en vertical (90°); el archivo solo indica cuánto falta girar.
        let turn = captureAngle - 90
        isLandscape = turn != 0 && abs(turn) != 180
        let hasAudio = session.outputs.contains(audioOutput)
        writer = try MovieWriter(url: url, size: Self.canvas, fps: Self.fps, videoSettings: settings,
                                 audioSettings: hasAudio ? audioOutput.recommendedAudioSettingsForAssetWriter(writingTo: .mov) as? [String: Any] : nil,
                                 begin: now, transform: Self.transform(degrees: turn))
        framesUntilSpaceCheck = 0
        return try await withCheckedThrowingContinuation { ending = $0 }
    }

    private var captureAngle: CGFloat { rotation?.videoRotationAngleForHorizonLevelCapture ?? 90 }

    /// Giro que deja el cuadro en el origen, como lo esperan los reproductores.
    static func transform(degrees: CGFloat) -> CGAffineTransform {
        let turn = CGAffineTransform(rotationAngle: degrees * .pi / 180)
        let box = CGRect(origin: .zero, size: canvas).applying(turn)
        return turn.concatenating(CGAffineTransform(translationX: -box.minX, y: -box.minY))
    }

    /// Los fotogramas ya capturados siguen en la estabilización: se esperan antes de cerrar, un segundo como máximo.
    func finishRecording() {
        guard let writer else { return }
        writer.stop(at: now)
        Task {
            try? await Task.sleep(for: .seconds(1))
            if self.writer === writer { end(notice: nil) }
        }
    }

    /// Cierra el archivo una sola vez, sea por el usuario o por el sistema.
    private func end(notice: String?) {
        guard let writer, let ending else { return }
        (self.writer, self.ending) = (nil, nil)
        if writer.skippedFrames > 0 { print("Captura dual: \(writer.skippedFrames) fotogramas no se escribieron.") }
        Task {
            do {
                try await writer.finish()
                ending.resume(returning: RecordingEnd(url: writer.url, notice: notice))
            } catch {
                ending.resume(throwing: error)
            }
        }
    }

    func pause() { writer?.pause(at: now) }
    func resume() { writer?.resume(at: now) }
    func recordedSeconds() -> Double { writer?.seconds ?? 0 }
    func setCorner(_ corner: PiPCorner) { self.corner = corner }

    // MARK: - Foto

    /// Toma ambas cámaras y las une. Sin sonido de obturador al grabar, para que no quede en el video.
    func takePhoto() async throws -> Data {
        guard photoDelegates.isEmpty, session.isRunning, let back, let front else { throw CaptureError("La foto no está disponible.") }
        defer { photoDelegates = [] }
        let orientation: CGImagePropertyOrientation = switch captureAngle { case 0: .left case 180: .right case 270: .down default: .up }
        // Una tras otra: dispararlas a la vez cierra el servicio de cámara de iOS 27.3 tras unas 15 fotos.
        let first = try await capture(back.photo)
        guard session.isRunning, front.photo.connection(with: .video)?.isActive == true else { throw CaptureError("La foto no está disponible.") }
        let second = try await capture(front.photo)
        // Fuera de la cola de captura, para no retrasar los fotogramas del video.
        let corner = corner
        return try await Task.detached { try PiPCompositor().photo(back: first, front: second, corner: corner, orientation: orientation) }.value
    }

    private func capture(_ output: AVCapturePhotoOutput) async throws -> Data {
        let settings = AVCapturePhotoSettings()
        settings.photoQualityPrioritization = .speed
        settings.maxPhotoDimensions = output.maxPhotoDimensions
        if writer != nil, output.isShutterSoundSuppressionSupported { settings.isShutterSoundSuppressionEnabled = true }
        return try await withCheckedThrowingContinuation { continuation in
            let delegate = PhotoDelegate(continuation)
            photoDelegates.append(delegate)
            output.capturePhoto(with: settings, delegate: delegate)
        }
    }

    // MARK: - Controles: actúan sobre la cámara trasera

    func setZoom(_ factor: Double) { back?.device.applyZoom(factor) }
    func setTorch(_ mode: AVCaptureDevice.TorchMode) { back?.device.applyTorch(mode) }
    func setExposureBias(_ bias: Float) { back?.device.applyExposureBias(bias) }
    func focus(at point: CGPoint, locked: Bool) { back?.device.applyFocus(at: point, locked: locked) }
}

/// Adaptador de los delegados de AVFoundation, que llaman en la cola del motor.
private nonisolated final class FrameDelegate: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate,
                                               AVCaptureAudioDataOutputSampleBufferDelegate, @unchecked Sendable {
    private weak var service: DualCaptureService?
    init(service: DualCaptureService) { self.service = service }

    func captureOutput(_ output: AVCaptureOutput, didOutput sample: CMSampleBuffer, from connection: AVCaptureConnection) {
        nonisolated(unsafe) let (sample, output) = (sample, output)
        service?.assumeIsolated { $0.receive(sample, from: output) }
    }
}
