import AVFoundation
import SwiftUI

/// Estado observable de la interfaz. Patrón Observador sobre `CaptureService`.
@Observable
final class CameraModel {
    private(set) var state = CaptureState.requestingPermission
    private(set) var configuration: CameraConfiguration
    private(set) var zoom = 1.0
    private(set) var torch = AVCaptureDevice.TorchMode.off
    private(set) var seconds = 0.0
    private(set) var lastClip: URL?
    private(set) var report: ClipReport?
    private(set) var thumbnail: UIImage?
    private(set) var pendingCount = 0
    private(set) var exposureBias: Float = 0
    var notice: String?

    let service = CaptureService()
    private let store = ClipStore.photos
    private var formats: [FormatDescriptor] = []
    private var isApplying = false
    private static let configurationKey = "configuration"

    var isRecording: Bool { state == .recording || state == .paused }

    init() {
        configuration = UserDefaults.standard.data(forKey: Self.configurationKey)
            .flatMap { try? JSONDecoder().decode(CameraConfiguration.self, from: $0) } ?? CameraConfiguration()
    }

    // MARK: - Arranque

    func start() async {
        guard state == .requestingPermission || state == .denied else { return }
        #if targetEnvironment(simulator)
        move(.ready)
        #else
        guard await AVCaptureDevice.requestAccess(for: .video) else { return move(.denied) }
        if await !AVCaptureDevice.requestAccess(for: .audio) { notice = "Sin micrófono: se graba sin audio." }
        formats = await service.formats()
        do {
            try await apply(configuration)
            await service.start()
            move(.ready)
        } catch {
            move(.error(error.localizedDescription))
        }
        pendingCount = store.pending().count
        if pendingCount > 0 { notice = "Hay clips sin guardar. Toca la miniatura." }
        #endif
    }

    // MARK: - Ajustes

    /// En el simulador no hay formatos, así que todo se muestra disponible.
    func isAvailable(_ change: (inout CameraConfiguration) -> Void) -> Bool {
        var candidate = configuration
        change(&candidate)
        return formats.isEmpty || FormatSelector.best(for: candidate, in: formats) != nil
    }

    func update(_ change: (inout CameraConfiguration) -> Void) {
        guard state == .ready, !isApplying else { return }
        isApplying = true
        var requested = configuration
        change(&requested)
        Task {
            defer { isApplying = false }
            do { try await apply(requested) } catch { notice = error.localizedDescription }
        }
    }

    private func apply(_ requested: CameraConfiguration) async throws {
        var requested = requested
        if requested.isFront { requested.ultraWide = false }
        #if targetEnvironment(simulator)
        configuration = requested
        #else
        let result = try await service.apply(requested)
        configuration = result.configuration
        if let message = result.notice { notice = message }
        await service.setZoom(ZoomPlan(display: zoom, isRecording: false, ultraWide: configuration.ultraWide, isFront: configuration.isFront).factor)
        await service.setExposureBias(exposureBias)
        await service.setTorch(torch)
        #endif
        UserDefaults.standard.set(try? JSONEncoder().encode(configuration), forKey: Self.configurationKey)
    }

    func toggleAction() {
        let enable = !configuration.action
        guard !enable || isAvailable({ $0.action = true }) else {
            notice = "Acción no admite \(configuration.fps) fps. Cambia a 60 fps."
            return
        }
        update { $0.action = enable }
    }

    func flipCamera() {
        zoom = 1
        update { $0.isFront.toggle(); $0.ultraWide = false }
    }

    func setZoom(_ display: Double) {
        let plan = ZoomPlan(display: display, isRecording: isRecording, ultraWide: configuration.ultraWide, isFront: configuration.isFront)
        zoom = plan.display
        if plan.ultraWide != configuration.ultraWide {
            update { $0.ultraWide = plan.ultraWide }
        } else {
            Task { await service.setZoom(plan.factor) }
        }
    }

    func cycleTorch() {
        guard !configuration.isFront else {
            notice = "La cámara frontal no tiene flash."
            return
        }
        torch = switch torch { case .off: .auto case .auto: .on default: .off }
        Task { await service.setTorch(torch) }
    }

    func setExposureBias(_ bias: Float) {
        exposureBias = bias
        Task { await service.setExposureBias(bias) }
    }

    func focus(at point: CGPoint) {
        Task { await service.focus(at: point) }
    }

    // MARK: - Grabación

    func toggleRecording() {
        switch state {
        case .ready:
            move(.starting)
            Task { await record() }
        case .recording, .paused:
            move(.finishing)
            Task { await service.finishRecording() }
        default:
            break
        }
    }

    func togglePause() {
        if state == .recording {
            move(.paused)
            Task { await service.pause() }
        } else if state == .paused {
            move(.recording)
            Task { await service.resume() }
        }
    }

    private func record() async {
        let url = store.newClipURL()
        let fps = configuration.fps
        move(.recording)
        let timer = Task {
            while !Task.isCancelled {
                seconds = await service.recordedSeconds()
                try? await Task.sleep(for: .milliseconds(200))
            }
        }
        do {
            _ = try await service.record(to: url, fps: fps)
            timer.cancel()
            move(.finishing)
            report = try? await ClipValidator.validate(url: url, nominalFPS: Double(fps))
            thumbnail = await Self.thumbnail(of: url)
            lastClip = url
            lastClip = try await store.save(url)
        } catch {
            timer.cancel()
            move(.finishing)
            notice = FileManager.default.fileExists(atPath: url.path)
                ? "No se guardó en Fotos. El clip quedó en la app."
                : error.localizedDescription
        }
        seconds = 0
        pendingCount = store.pending().count
        move(.ready)
    }

    func retryPending() async {
        for url in store.pending() {
            do { lastClip = try await store.save(url) } catch {
                notice = "No se pudo guardar. Revisa el permiso de Fotos en Ajustes."
                break
            }
        }
        pendingCount = store.pending().count
    }

    private static func thumbnail(of url: URL) async -> UIImage? {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 200, height: 200)
        return try? await UIImage(cgImage: generator.image(at: .zero).image)
    }

    /// Las transiciones no declaradas se ignoran.
    private func move(_ next: CaptureState) {
        if state.canTransition(to: next) { state = next }
    }
}
