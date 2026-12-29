#if DEBUG
import AVFoundation
import Photos

/// Combinación de captura que se mide en el dispositivo.
nonisolated struct ProbeCase: Sendable {
    var name: String
    var deviceType = AVCaptureDevice.DeviceType.builtInWideAngleCamera
    var position = AVCaptureDevice.Position.back
    var width = 1920
    var height = 1080
    var codec = AVVideoCodecType.h264
    var hdr = false
    var stabilization = AVCaptureVideoStabilizationMode.off
    var takesPhoto = false
    var spatialAudio = false
    var lockedDuration = false
    var fullRateIntent = false
    var seconds = 10.0
    var savesToPhotos = false
}

/// Resultado de una combinación.
nonisolated struct ProbeResult: Codable, Sendable {
    var name: String
    var file: String
    var format: FormatDescriptor?
    var report: ClipReport?
    var minFrameDuration = 0.0
    var maxFrameDuration = 0.0
    var activeStabilization = 0
    var hardwareCost: Float = 0
    var pressure = ""
    var availableCodecs: [String] = []
    var savedToPhotos = false
    var error: String?
}

/// Capacidades del dispositivo que no dependen de una grabación.
nonisolated struct ProbeDevice: Codable, Sendable {
    var deviceType: String
    var isFront: Bool
    var switchOverZoomFactors: [Double]
    var displayZoomMultiplier: Double
    var hasTorch: Bool
}

/// Herramienta de diagnóstico: enumera formatos y graba cada combinación candidata a 120 fps.
actor FormatProbe {
    nonisolated(unsafe) let session = AVCaptureSession()
    private let movieOutput = AVCaptureMovieFileOutput()
    private let folder = URL.documentsDirectory.appending(path: "probe")
    private var delegate: RecordingDelegate?

    private static let deviceTypes: [AVCaptureDevice.DeviceType] =
        [.builtInWideAngleCamera, .builtInUltraWideCamera, .builtInDualWideCamera]

    func requestPermissions() async -> Bool {
        let video = await AVCaptureDevice.requestAccess(for: .video)
        _ = await AVCaptureDevice.requestAccess(for: .audio)
        _ = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        return video
    }

    /// Deja la vista previa activa para encuadrar antes de medir.
    func prepare() {
        do {
            try configure(ProbeCase(name: "vista previa"))
            session.startRunning()
        } catch {
            print("probe: \(error)")
        }
    }

    func run(progress: @Sendable @escaping (String) -> Void) async {
        try? FileManager.default.removeItem(at: folder)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        exportCapabilities()

        let cases = plannedCases()
        var results: [ProbeResult] = []
        for (index, probeCase) in cases.enumerated() {
            progress("\(index + 1) de \(cases.count): \(probeCase.name)")
            results.append(await measure(probeCase, file: String(format: "case-%02d.mov", index)))
            write(results, to: "results.json")
        }
        progress("Listo: \(results.count) mediciones")
        print("probe: terminado")
    }

    // MARK: - Capacidades

    private func devices() -> [AVCaptureDevice] {
        AVCaptureDevice.DiscoverySession(deviceTypes: Self.deviceTypes + [.builtInTrueDepthCamera],
                                         mediaType: .video, position: .unspecified).devices
    }

    private func exportCapabilities() {
        let all = devices()
        write(all.flatMap { device in
            device.formats.map { FormatDescriptor($0, deviceType: device.deviceType, isFront: device.position == .front) }
        }, to: "formats.json")
        write(all.map { device in
            ProbeDevice(deviceType: device.deviceType.rawValue,
                        isFront: device.position == .front,
                        switchOverZoomFactors: device.virtualDeviceSwitchOverVideoZoomFactors.map(\.doubleValue),
                        displayZoomMultiplier: device.displayVideoZoomFactorMultiplier,
                        hasTorch: device.hasTorch)
        }, to: "devices.json")
    }

    // MARK: - Combinaciones

    private func plannedCases() -> [ProbeCase] {
        var cases = [
            ProbeCase(name: "1080p H.264 SDR (base)"),
            ProbeCase(name: "1080p HEVC SDR", codec: .hevc),
            ProbeCase(name: "1080p HEVC HDR", codec: .hevc, hdr: true),
            ProbeCase(name: "1080p H.264 con foto", takesPhoto: true),
            ProbeCase(name: "1080p H.264 audio espacial", spatialAudio: true),
            ProbeCase(name: "1080p H.264 duración bloqueada", lockedDuration: true),
            ProbeCase(name: "4K H.264", width: 3840, height: 2160),
            ProbeCase(name: "4K HEVC", width: 3840, height: 2160, codec: .hevc),
            ProbeCase(name: "1080p H.264 cámara dual", deviceType: .builtInDualWideCamera),
            ProbeCase(name: "1080p H.264 ultra gran angular", deviceType: .builtInUltraWideCamera),
            ProbeCase(name: "1080p H.264 frontal", position: .front),
        ]
        let names = ["estándar", "cinemática", "cinemática extendida", "acción", "baja latencia"]
        let modes: [AVCaptureVideoStabilizationMode] = [.standard, .cinematic, .cinematicExtended, .cinematicExtendedEnhanced, .lowLatency]
        cases += zip(names, modes).map { ProbeCase(name: "1080p H.264 estabilización \($0)", stabilization: $1) }
        cases += [
            ProbeCase(name: "Fotos sin marca (4 s)", seconds: 4, savesToPhotos: true),
            ProbeCase(name: "Fotos con marca de velocidad normal (8 s)", fullRateIntent: true, seconds: 8, savesToPhotos: true),
        ]
        return cases
    }

    // MARK: - Medición

    /// Orden obligatorio: entradas y salidas, formato, color, duración de fotograma, códec y estabilización.
    @discardableResult
    private func configure(_ probeCase: ProbeCase) throws -> (AVCaptureDevice, FormatDescriptor, AVCapturePhotoOutput?) {
        guard let device = AVCaptureDevice.default(probeCase.deviceType, for: .video, position: probeCase.position) else {
            throw ProbeError("la cámara no existe")
        }
        let candidates = device.formats.map { ($0, FormatDescriptor($0, deviceType: device.deviceType, isFront: device.position == .front)) }
        let pixelFormats = probeCase.hdr ? ["x420"] : ["420v", "420f"]
        guard let (format, descriptor) = candidates
            .filter({ _, d in
                d.width == probeCase.width && d.height == probeCase.height && d.maxFPS >= 120
                    && pixelFormats.contains(d.pixelFormat) && (!probeCase.hdr || d.supportsHLG)
                    && (probeCase.stabilization == .off || d.stabilizationModes.contains(probeCase.stabilization.rawValue))
            })
            .min(by: { ($0.1.maxFPS, $0.1.isBinned ? 1 : 0) < ($1.1.maxFPS, $1.1.isBinned ? 1 : 0) })
        else { throw ProbeError("sin formato a 120 fps para esta combinación") }

        session.beginConfiguration()
        defer { session.commitConfiguration() }
        session.inputs.forEach(session.removeInput)
        session.outputs.forEach(session.removeOutput)
        session.sessionPreset = .inputPriority
        session.automaticallyConfiguresCaptureDeviceForWideColor = false

        let video = try AVCaptureDeviceInput(device: device)
        guard session.canAddInput(video) else { throw ProbeError("no se puede agregar la cámara") }
        session.addInput(video)
        if let microphone = AVCaptureDevice.default(for: .audio),
           let audio = try? AVCaptureDeviceInput(device: microphone), session.canAddInput(audio) {
            session.addInput(audio)
            if probeCase.spatialAudio {
                guard audio.isMultichannelAudioModeSupported(.firstOrderAmbisonics) else { throw ProbeError("sin audio espacial") }
                audio.multichannelAudioMode = .firstOrderAmbisonics
            }
        }
        guard session.canAddOutput(movieOutput) else { throw ProbeError("no se puede agregar la salida de video") }
        session.addOutput(movieOutput)
        var photo: AVCapturePhotoOutput?
        if probeCase.takesPhoto {
            let output = AVCapturePhotoOutput()
            guard session.canAddOutput(output) else { throw ProbeError("no se puede agregar la salida de foto") }
            session.addOutput(output)
            photo = output
        }

        try device.lockForConfiguration()
        defer { device.unlockForConfiguration() }
        device.activeFormat = format
        if format.isVideoHDRSupported {
            device.automaticallyAdjustsVideoHDREnabled = false
            device.isVideoHDREnabled = false
        }
        device.activeColorSpace = probeCase.hdr ? .HLG_BT2020 : .sRGB
        let duration = CMTime(value: 1, timescale: 120)
        if probeCase.lockedDuration {
            let minimum = device.minSupportedLockedVideoFrameDuration
            guard video.isLockedVideoFrameDurationSupported, minimum.isValid, minimum <= duration else {
                throw ProbeError("sin duración bloqueada a 120")
            }
            video.activeLockedVideoFrameDuration = duration
        } else {
            device.activeVideoMinFrameDuration = duration
            device.activeVideoMaxFrameDuration = duration
        }
        return (device, descriptor, photo)
    }

    private func measure(_ probeCase: ProbeCase, file: String) async -> ProbeResult {
        var result = ProbeResult(name: probeCase.name, file: file)
        do {
            let (device, descriptor, photo) = try configure(probeCase)
            result.format = descriptor
            guard let connection = movieOutput.connection(with: .video) else { throw ProbeError("sin conexión de video") }
            result.availableCodecs = movieOutput.availableVideoCodecTypes.map(\.rawValue)
            guard movieOutput.availableVideoCodecTypes.contains(probeCase.codec) else { throw ProbeError("códec no disponible") }
            movieOutput.setOutputSettings([AVVideoCodecKey: probeCase.codec], for: connection)
            connection.preferredVideoStabilizationMode = probeCase.stabilization
            movieOutput.metadata = probeCase.fullRateIntent ? [Self.fullRateIntentItem()] : []

            if !session.isRunning { session.startRunning() }
            try await Task.sleep(for: .seconds(1.5))

            let url = folder.appending(path: file)
            let photoDelegate = ProbePhotoDelegate()
            _ = try await withCheckedThrowingContinuation { continuation in
                let delegate = RecordingDelegate(continuation)
                self.delegate = delegate
                movieOutput.startRecording(to: url, recordingDelegate: delegate)
                Task {
                    try? await Task.sleep(for: .seconds(probeCase.seconds / 2))
                    photo?.capturePhoto(with: AVCapturePhotoSettings(), delegate: photoDelegate)
                    try? await Task.sleep(for: .seconds(probeCase.seconds / 2))
                    movieOutput.stopRecording()
                }
            }

            result.minFrameDuration = device.activeVideoMinFrameDuration.seconds
            result.maxFrameDuration = device.activeVideoMaxFrameDuration.seconds
            result.activeStabilization = connection.activeVideoStabilizationMode.rawValue
            result.hardwareCost = session.hardwareCost
            result.pressure = device.systemPressureState.level.rawValue
            result.report = try await ClipValidator.validate(url: url, nominalFPS: 120)
            if probeCase.savesToPhotos {
                try await PHPhotoLibrary.shared().performChanges {
                    _ = PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: url)
                }
                result.savedToPhotos = true
            }
        } catch {
            result.error = "\(error)"
        }
        print("probe: \(result.name) fps=\(result.report?.effectiveFPS ?? 0) perdidos=\(result.report?.droppedFrames ?? -1) error=\(result.error ?? "-")")
        return result
    }

    private static func fullRateIntentItem() -> AVMetadataItem {
        let item = AVMutableMetadataItem()
        item.identifier = .quickTimeMetadataFullFrameRatePlaybackIntent
        item.value = NSNumber(value: UInt8(1))
        item.dataType = kCMMetadataBaseDataType_UInt8 as String
        return item
    }

    private func write(_ value: some Encodable, to name: String) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        do {
            try encoder.encode(value).write(to: folder.appending(path: name))
        } catch {
            print("probe: no se pudo escribir \(name): \(error)")
        }
    }
}

nonisolated private struct ProbeError: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}

/// La foto solo sirve para medir si afecta la grabación; se descarta.
nonisolated private final class ProbePhotoDelegate: NSObject, AVCapturePhotoCaptureDelegate, Sendable {
    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {}
}
#endif
