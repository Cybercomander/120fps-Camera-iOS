import AVFoundation
import CoreImage
import Foundation
import Testing
import UIKit
@testable import _20fps_Camera_iOS

struct ZoomDialTests {
    @Test func oneOctaveOfDragDoublesOrHalvesTheZoom() {
        #expect(abs(ZoomDial.zoom(from: 1, dragged: -ZoomDial.pointsPerOctave) - 2) < 0.001)
        #expect(abs(ZoomDial.zoom(from: 1, dragged: ZoomDial.pointsPerOctave) - 0.5) < 0.001)
        #expect(ZoomDial.zoom(from: 1.7, dragged: 0) == 1.7)
    }
}

@MainActor
struct TopBarOrderTests {
    @Test(arguments: [
        (CameraControl.format, -1, "flash,format,action"), (.flash, 1, "action,flash,format"),
        (.flash, -1, "flash,action,format"), (.format, 1, "flash,action,format"), (.exposure, 1, "flash,action,format"),
    ])
    func movesOnePlaceWithinTheBar(control: CameraControl, offset: Int, expected: String) {
        #expect(CameraControl.moving(control, by: offset, in: "flash,action,format") == expected)
    }

    @Test func droppingTakesTheTargetPlace() {
        #expect(CameraControl.moving(.flash, to: .format, in: "flash,action,format") == "action,format,flash")
        #expect(CameraControl.moving(.format, to: .flash, in: "flash,action,format") == "format,flash,action")
    }
}

@MainActor
struct FocusTests {
    private let model = CameraModel(state: .ready)

    @Test func dragAdjustsExposureWithinRange() {
        model.focus(at: CGPoint(x: 0.5, y: 0.5))
        model.setFocusBias(1)
        #expect(model.focusBias == 1)
        model.setFocusBias(9)
        #expect(model.focusBias == 2)
    }

    @Test func sceneChangeReturnsToAutomatic() {
        model.focus(at: CGPoint(x: 0.2, y: 0.2))
        model.setFocusBias(1)
        model.handle(.subjectChanged)
        #expect(model.focusBias == 0)
    }

    @Test func lockSurvivesASceneChangeUntilTheNextTap() {
        model.focus(at: CGPoint(x: 0.2, y: 0.2), locked: true)
        model.setFocusBias(1)
        model.handle(.subjectChanged)
        #expect(model.isFocusLocked && model.focusBias == 1)
        model.focus(at: CGPoint(x: 0.5, y: 0.5))
        #expect(!model.isFocusLocked && model.focusBias == 0)
    }
}

@MainActor
struct CameraControlButtonTests {
    @Test func valuesFromTheButtonReachTheInterface() {
        let model = CameraModel(state: .ready)
        model.handle(.zoomed(3))
        model.handle(.exposed(-1))
        #expect(model.zoom == 3 && model.exposureBias == -1)
    }

    @Test func ultraWideFactorIsShownAsHalf() {
        #expect(ZoomPlan.display(factor: 1, ultraWide: true) == 0.5)
        #expect(ZoomPlan.display(factor: 3, ultraWide: false) == 3)
    }
}

#if !targetEnvironment(simulator)
/// Usa la cámara real: comprueba que las fotos no le quitan fotogramas al video de 120 fps.
@Suite(.serialized) struct RealCameraTests {
    /// Compartido como en la app: dos sesiones a la vez se quitan la cámara.
    private static let shared = CaptureService()
    private var service: CaptureService { Self.shared }

    @Test func photosDoNotDropFrames() async throws {
        _ = try await service.apply(CameraConfiguration())
        await service.start()
        #expect(service.session.controls.count == 3)
        try await Task.sleep(for: .seconds(1))
        let url = URL.temporaryDirectory.appending(path: "\(UUID().uuidString).mov")
        defer { try? FileManager.default.removeItem(at: url) }
        let recording = Task { try await service.record(to: url, fps: 120) }
        for _ in 0..<3 {
            try await Task.sleep(for: .seconds(2))
            #expect(try await service.takePhoto().data.count > 10_000)
        }
        try await Task.sleep(for: .seconds(2))
        await service.finishRecording()
        _ = try await recording.value
        let report = try await ClipValidator.validate(url: url, nominalFPS: 120)
        print("FOTO-REAL \(report)")
        #expect(report.droppedFrames == 0 && report.effectiveFPS > 119.9)
    }

    @Test func oneMinuteKeepsEveryFrame() async throws {
        await MainActor.run { UIApplication.shared.isIdleTimerDisabled = true } // Igual que la app.
        _ = try await service.apply(CameraConfiguration())
        await service.start()
        try await Task.sleep(for: .seconds(1))
        let url = URL.temporaryDirectory.appending(path: "\(UUID().uuidString).mov")
        defer { try? FileManager.default.removeItem(at: url) }
        let observer = NotificationCenter.default.addObserver(
            forName: AVCaptureSession.wasInterruptedNotification, object: nil, queue: nil
        ) { print("INTERRUPCION razón \($0.userInfo?[AVCaptureSessionInterruptionReasonKey] ?? "?") (1 = app en segundo plano)") }
        defer { NotificationCenter.default.removeObserver(observer) }
        let recording = Task { try await service.record(to: url, fps: 120) }
        try await Task.sleep(for: .seconds(61))
        await service.finishRecording()
        let end = try await recording.value
        let report = try await ClipValidator.validate(url: url, nominalFPS: 120)
        print("MINUTO-REAL \(report) motivo: \(end.notice ?? "ninguno")")
        #expect(end.notice == nil)
        #expect(report.frameCount > 7_100 && report.droppedFrames == 0 && report.effectiveFPS > 119.9)
    }

    /// Cada cámara debe entregar cuadros verticales con su ángulo; si no, el recuadro sale girado y aplastado.
    @Test func everyCameraDeliversPortraitFrames() async throws {
        await service.stop()
        for (position, lens) in [(AVCaptureDevice.Position.back, AVCaptureDevice.DeviceType.builtInWideAngleCamera),
                                 (.back, .builtInUltraWideCamera), (.front, .builtInWideAngleCamera)] {
            let device = try #require(AVCaptureDevice.default(lens, for: .video, position: position))
            let session = AVCaptureSession(), output = AVCaptureVideoDataOutput(), probe = FrameSizeProbe()
            session.addInput(try AVCaptureDeviceInput(device: device))
            session.addOutput(output)
            output.setSampleBufferDelegate(probe, queue: DispatchQueue(label: "prueba"))
            output.connection(with: .video)?.videoRotationAngle = device.portraitAngle
            session.startRunning()
            let size = await probe.sizes.first { _ in true }
            session.stopRunning()
            print("ORIENTACION-REAL \(position.rawValue) \(device.portraitAngle) \(size ?? .zero)")
            #expect(size.map { $0.height > $0.width } == true)
        }
    }

    /// Dos cámaras, tres fotos y vuelta a una cámara: todo comparte el mismo hardware.
    @Test func dualKeepsSixtyFramesAndReturnsTheCamera() async throws {
        await service.stop()
        let dual = DualCaptureService(eventSink: service.eventSink)
        _ = try await dual.apply(CameraConfiguration(dual: true).effective)
        await dual.start()
        try await Task.sleep(for: .seconds(1))
        let url = URL.temporaryDirectory.appending(path: "\(UUID().uuidString).mov")
        defer { try? FileManager.default.removeItem(at: url) }
        let recording = Task { try await dual.record(to: url, fps: 60) }
        for _ in 0..<3 {
            try await Task.sleep(for: .seconds(4))
            let data = try await dual.takePhoto().data
            let photo = try #require(CIImage(data: data))
            print("DUAL-REAL foto \(photo.extent.size)")
            #expect(min(photo.extent.width, photo.extent.height) > 1_080, "Más detalle que un fotograma del video")
        }
        try await Task.sleep(for: .seconds(4))
        let cost = (dual.session.hardwareCost, dual.session.systemPressureCost)
        await dual.finishRecording()
        let end = try await recording.value
        let report = try await ClipValidator.validate(url: url, nominalFPS: 60)
        print("DUAL-REAL \(report) costos \(cost) motivo \(end.notice ?? "ninguno")")
        #expect(report.droppedFrames == 0 && report.effectiveFPS > 59.9 && report.frameCount > 900)
        #expect(cost.0 <= 1 && cost.1 <= 1)
        let asset = AVURLAsset(url: url)
        #expect(try await asset.loadTracks(withMediaType: .video).count == 1)
        let audio = try await asset.loadTracks(withMediaType: .audio)
        #expect(audio.count == 1)
        let format = try #require(try await audio.first?.load(.formatDescriptions).first)
        #expect(format.audioStreamBasicDescription?.mChannelsPerFrame == 2)
        await dual.stop()

        _ = try await service.apply(CameraConfiguration())
        await service.start()
        try await Task.sleep(for: .seconds(1))
        let single = URL.temporaryDirectory.appending(path: "\(UUID().uuidString).mov")
        defer { try? FileManager.default.removeItem(at: single) }
        let second = Task { try await service.record(to: single, fps: 120) }
        try await Task.sleep(for: .seconds(3))
        await service.finishRecording()
        _ = try await second.value
        #expect(try await ClipValidator.validate(url: single, nominalFPS: 120).effectiveFPS > 119.9)

        // De vuelta a dual: la otra sesión dejó las cámaras en un formato que no admite dos a la vez.
        await service.stop()
        _ = try await dual.apply(CameraConfiguration(dual: true).effective)
        await dual.start()
        try await Task.sleep(for: .seconds(1))
        let again = URL.temporaryDirectory.appending(path: "\(UUID().uuidString).mov")
        defer { try? FileManager.default.removeItem(at: again) }
        let third = Task { try await dual.record(to: again, fps: 60) }
        try await Task.sleep(for: .seconds(3))
        await dual.finishRecording()
        _ = try await third.value
        await dual.stop()
        let last = try await ClipValidator.validate(url: again, nominalFPS: 60)
        let tracks = try await AVURLAsset(url: again).load(.tracks)
        let durations = try await (tracks[0].load(.timeRange).duration.seconds, tracks[1].load(.timeRange).duration.seconds)
        print("REGRESO-REAL \(last) duraciones \(durations)")
        #expect(last.droppedFrames == 0 && last.effectiveFPS > 59.9)
        #expect(abs(durations.0 - 3) < 0.15 && abs(durations.0 - durations.1) < 0.1, "Audio y video cubren lo mismo")
    }

    /// Enfocar y cambiar la apertura en CINE no debe lanzar excepciones; al grabar no se pierden fotogramas.
    @Test(arguments: [false, true]) func cineRecordsAndFocuses(isFront: Bool) async throws {
        _ = try await service.apply({ var c = CameraConfiguration(isFront: isFront, mode: .cine); c.lockWhiteBalance = true; return c.effective }())
        await service.start()
        await service.setZoom(isFront ? 1 : 2)
        await service.setAperture(2)
        try await Task.sleep(for: .seconds(1))
        await service.focus(at: CGPoint(x: 0.5, y: 0.5), locked: false)
        let url = URL.temporaryDirectory.appending(path: "\(UUID().uuidString).mov")
        defer { try? FileManager.default.removeItem(at: url) }
        let recording = Task { try await service.record(to: url, fps: 30) }
        try await Task.sleep(for: .seconds(3))
        await service.focus(at: CGPoint(x: 0.3, y: 0.3), locked: true)
        let photo = try? await service.takePhoto()
        try await Task.sleep(for: .seconds(5))
        await service.finishRecording()
        _ = try await recording.value
        let report = try await ClipValidator.validate(url: url, nominalFPS: 30)
        let tracks = try await AVURLAsset(url: url).load(.tracks).map(\.mediaType.rawValue)
        print("CINE-REAL frontal=\(isFront) \(report) pistas=\(tracks) foto=\(photo?.data.count ?? 0)")
        #expect(report.droppedFrames == 0 && report.effectiveFPS > 29.9)
        #expect(tracks.count > 2, "Sin la pista de profundidad, Fotos no puede cambiar el enfoque")
    }

    private func shoot(_ change: (inout CameraConfiguration) -> Void, zoom: Double = 1) async throws -> (photo: PhotoCapture, size: CGSize) {
        var configuration = CameraConfiguration(mode: .photo)
        change(&configuration)
        configuration = configuration.effective
        _ = try await service.apply(configuration)
        await service.start()
        await service.setZoom(ZoomPlan(display: zoom, isRecording: false, configuration).factor)
        try await Task.sleep(for: .milliseconds(1_200))
        let photo = try await service.takePhoto()
        let size = try #require(CIImage(data: photo.data, options: [.applyOrientationProperty: true])).extent.size
        print("AJUSTES-REAL \(configuration.photoSize) frontal=\(configuration.isFront) \(size) proxy=\(photo.isProxy) live=\(photo.livePhoto != nil) \(photo.notice ?? "")")
        return (photo, size)
    }

    @Test(arguments: [false, true]) func photoSizesMatchTheChoice(isFront: Bool) async throws {
        for size in PhotoSize.allCases where !(isFront && size == .mp48) {
            let result = try await shoot({ $0.isFront = isFront; $0.photoSize = size })
            // La foto provisional de 24 MP mide 12: Fotos entrega la grande.
            #expect(result.photo.isProxy == (size == .mp24))
            // A oscuras iOS entrega 12 MP y la app lo explica.
            let expected = size == .mp48 && result.photo.notice == nil ? 48.8 : 12.2
            #expect(abs(result.size.width * result.size.height / 1_000_000 - expected) < expected * 0.05)
        }
        let ultraWide = try await shoot({ $0.isFront = isFront; $0.jpeg = true }, zoom: isFront ? 1 : 0.5)
        #expect(ultraWide.photo.data.starts(with: [0xFF, 0xD8]), "JPEG")
    }

    /// Graba con los ajustes dados y mide el archivo.
    private func record(seconds: Double, _ change: (inout CameraConfiguration) -> Void, check: (URL) async throws -> Void = { _ in }) async throws -> ClipReport {
        var configuration = CameraConfiguration()
        change(&configuration)
        configuration = configuration.effective
        _ = try await service.apply(configuration)
        await service.start()
        await service.setZoom(ZoomPlan(display: 1, isRecording: false, configuration).factor)
        try await Task.sleep(for: .seconds(1))
        let url = URL.temporaryDirectory.appending(path: "\(UUID().uuidString).mov")
        defer { try? FileManager.default.removeItem(at: url) }
        let recording = Task { try await service.record(to: url, fps: configuration.fps) }
        try await Task.sleep(for: .seconds(seconds))
        await service.finishRecording()
        _ = try await recording.value
        let report = try await ClipValidator.validate(url: url, nominalFPS: Double(configuration.fps))
        print("TIPO-REAL \(configuration.kind) frontal=\(configuration.isFront) \(report)")
        try await check(url)
        return report
    }

    @Test func slowMotionKeepsEveryFrame() async throws {
        let back = try await record(seconds: 5) { $0.kind = .slow }
        #expect(back.effectiveFPS > 239 && back.droppedFrames == 0)
        let front = try await record(seconds: 3) { $0.kind = .slow; $0.isFront = true }
        #expect(front.effectiveFPS > 119.5 && front.droppedFrames == 0)
    }

    @Test func spatialVideoHasTwoViews() async throws {
        let report = try await record(seconds: 4, { $0.kind = .spatial }) { url in
            let stereo = try await AVURLAsset(url: url).loadTracks(withMediaCharacteristic: .containsStereoMultiviewVideo)
            #expect(!stereo.isEmpty)
        }
        #expect(report.droppedFrames == 0 && report.effectiveFPS > 29.9)
    }

    @Test func timelapseIsShortAndReturnsToNormal() async throws {
        let report = try await record(seconds: 20.3) { $0.kind = .timelapse }
        #expect((38...42).contains(report.frameCount) && report.droppedFrames == 0)
        #expect(report.height > report.width || report.width > report.height)
        let normal = try await record(seconds: 3) { $0.kind = .normal }
        #expect(normal.effectiveFPS > 119.9 && normal.droppedFrames == 0)
    }

    @Test(arguments: [(AudioMode.spatial, [2, 4]), (.stereo, [2]), (.mono, [1])])
    func soundHasTheChosenChannels(audio: AudioMode, channels: [Int]) async throws {
        _ = try await record(seconds: 2, { $0.audio = audio; $0.lockWhiteBalance = true; $0.enhancedStabilization = true }) { url in
            var found: Set<Int> = []
            for track in try await AVURLAsset(url: url).loadTracks(withMediaType: .audio) {
                for format in try await track.load(.formatDescriptions) { found.insert(Int(format.audioStreamBasicDescription?.mChannelsPerFrame ?? 0)) }
            }
            print("SONIDO-REAL \(audio) canales=\(found.sorted())")
            #expect(found == Set(channels))
        }
        let camera = service.session.inputs.compactMap { ($0 as? AVCaptureDeviceInput)?.device }.first { $0.hasMediaType(.video) }
        #expect(camera?.whiteBalanceMode == .continuousAutoWhiteBalance)
    }

    /// Al apagarlos, los fps fijos deben volver sin cerrar la app.
    @Test func automaticFrameRateCanBeTurnedOff() async throws {
        let automatic = try await record(seconds: 2) { $0.fps = 60; $0.autoFPS = true }
        #expect(automatic.frameCount > 40)
        let fixed = try await record(seconds: 2) { $0.fps = 60 }
        #expect(fixed.effectiveFPS > 59.9 && fixed.droppedFrames == 0)
    }

    @Test func burstKeepsEveryPhoto() async throws {
        _ = try await shoot({ $0.live = true })
        let start = Date()
        var count = 0
        while Date().timeIntervalSince(start) < 3 {
            #expect(try await service.takePhoto(burst: true).data.count > 10_000)
            count += 1
        }
        print("RAFAGA-REAL \(count) fotos en 3 s")
        #expect(count >= 6)
    }

    @Test(arguments: [PhotoSize.mp12, .mp24]) func livePhotoHasItsMovie(size: PhotoSize) async throws {
        let photo = try await shoot({ $0.live = true; $0.photoSize = size }).photo
        let movie = try #require(photo.livePhoto)
        defer { try? FileManager.default.removeItem(at: movie) }
        let seconds = try await AVURLAsset(url: movie).load(.duration).seconds
        #expect((0.5...4).contains(seconds), "\(seconds)")
        #expect(photo.notice == nil)
    }

    @Test(arguments: [false, true]) func portraitIsBlurred(isFront: Bool) async throws {
        let result = try await shoot({ $0.isFront = isFront; $0.portrait = true; $0.portraitAperture = 2; $0.aspect = .square })
        #expect(result.photo.notice == nil, "Sin aviso, la foto traía profundidad y se desenfocó")
        #expect(result.size.width == result.size.height)
    }

    @Test func frontFramingChangesTheShape() async throws {
        let portrait = try await shoot({ $0.isFront = true; $0.framing = .portrait }).size
        #expect(portrait.height > portrait.width)
        let landscape = try await shoot({ $0.isFront = true; $0.framing = .landscape }).size
        #expect(landscape.width > landscape.height)
        #expect(try await shoot({ $0.isFront = true; $0.framing = .auto }).size.width > 1_000)
    }

    @Test func photoModeTakesLargePhotosAndReturnsToVideo() async throws {
        for configuration in [CameraConfiguration(mode: .photo), CameraConfiguration(isFront: true, mode: .photo), CameraConfiguration(ultraWide: true, mode: .photo)] {
            _ = try await service.apply(configuration)
            await service.start()
            try await Task.sleep(for: .seconds(1))
            let photo = try #require(CIImage(data: try await service.takePhoto().data))
            print("MODOFOTO-REAL \(photo.extent.size) frontal=\(configuration.isFront) .5=\(configuration.ultraWide) admite=\(service.session.inputs.compactMap { ($0 as? AVCaptureDeviceInput)?.device.activeFormat.supportedMaxPhotoDimensions.map(\.width) })")
            #expect(photo.extent.width * photo.extent.height > 10_000_000)
        }
        _ = try await service.apply(CameraConfiguration())
        try await Task.sleep(for: .seconds(1))
        let url = URL.temporaryDirectory.appending(path: "\(UUID().uuidString).mov")
        defer { try? FileManager.default.removeItem(at: url) }
        let recording = Task { try await service.record(to: url, fps: 120) }
        try await Task.sleep(for: .seconds(3))
        await service.finishRecording()
        _ = try await recording.value
        #expect(try await ClipValidator.validate(url: url, nominalFPS: 120).effectiveFPS > 119.9)
    }
}
#endif

final class FrameSizeProbe: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, Sendable {
    let sizes: AsyncStream<CGSize>
    private let sink: AsyncStream<CGSize>.Continuation
    override init() { (sizes, sink) = AsyncStream.makeStream() }

    func captureOutput(_ output: AVCaptureOutput, didOutput sample: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let image = CMSampleBufferGetImageBuffer(sample) else { return }
        sink.yield(CGSize(width: CVPixelBufferGetWidth(image), height: CVPixelBufferGetHeight(image)))
    }
}
