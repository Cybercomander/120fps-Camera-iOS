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
    /// Ajuste temporal del punto de enfoque; se suma a `exposureBias`.
    private(set) var focusBias: Float = 0
    private(set) var isFocusLocked = false
    var notice: String?

    let service = CaptureService()
    private let recorder: any ClipRecorder
    private let store: ClipStore
    private let defaults: UserDefaults
    private(set) var isSaving = false
    private(set) var recordingTask: Task<Void, Never>?
    private var measureTask: Task<Void, Never>?
    private var eventsTask: Task<Void, Never>?
    private var stopReason: String?
    private var pressure = ThermalPolicy.normal
    private var backgroundTask = UIBackgroundTaskIdentifier.invalid
    private var formats: [FormatDescriptor] = []
    private var isApplying = false
    private static let configurationKey = "configuration"

    var isRecording: Bool { state == .recording || state == .paused }

    init(recorder: (any ClipRecorder)? = nil, store: ClipStore = .photos, state: CaptureState = .requestingPermission,
         defaults: UserDefaults = .standard) {
        self.recorder = recorder ?? service
        self.store = store
        self.state = state
        self.defaults = defaults
        configuration = defaults.data(forKey: Self.configurationKey)
            .flatMap { try? JSONDecoder().decode(CameraConfiguration.self, from: $0) } ?? CameraConfiguration()
        configuration.ultraWide = false // El zoom siempre inicia en 1×, que usa el lente principal.
        configuration.mode = .video
        if FileManager.default.fileExists(atPath: store.lastClip.path) { lastClip = store.lastClip }
    }

    // MARK: - Arranque

    /// Enciende la cámara al abrir la app y la recupera al volver o tras un error.
    func start() async {
        guard !isApplying else { return }
        isApplying = true
        defer { isApplying = false }
        switch state {
        case .requestingPermission, .denied, .error: break
        case .ready: return await service.start()
        default: return
        }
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
            if eventsTask == nil { eventsTask = Task { for await event in service.events { handle(event) } } }
        } catch {
            move(.error(error.localizedDescription))
        }
        pendingCount = store.pending().count
        if pendingCount > 0 { notice = "Hay clips sin guardar. Toca la miniatura." }
        #endif
        if thumbnail == nil, let lastClip { thumbnail = await Self.thumbnail(of: lastClip) }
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
            do {
                try await apply(requested)
                isApplying = false
                setZoom(zoom) // El zoom pudo cruzar a otro lente mientras se aplicaba el cambio.
            } catch {
                isApplying = false
                if !configuration.ultraWide { zoom = max(zoom, 1) }
                notice = error.localizedDescription
            }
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
        isFocusLocked = false
        focusBias = 0
        await service.focus(at: CGPoint(x: 0.5, y: 0.5), locked: false)
        await service.setExposureBias(exposureBias)
        await service.setTorch(torch)
        #endif
        defaults.set(try? JSONEncoder().encode(configuration), forKey: Self.configurationKey)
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
        applyExposureBias()
    }

    func setFocusBias(_ bias: Float) {
        focusBias = min(max(bias, -2), 2)
        applyExposureBias()
    }

    private func applyExposureBias() {
        let total = exposureBias + focusBias
        Task { await service.setExposureBias(total) }
    }

    func focus(at point: CGPoint, locked: Bool = false) {
        isFocusLocked = locked
        setFocusBias(0)
        Task { await service.focus(at: point, locked: locked) }
    }

    // MARK: - Grabación

    func toggleRecording() {
        switch state {
        case .ready:
            // Grabar a mitad de un cambio anotaría los fps anteriores y omitiría la marca de velocidad normal.
            guard !isApplying else { return }
            guard pressure != .stop else {
                notice = "El iPhone está muy caliente. Espera a que se enfríe para grabar."
                return
            }
            move(.starting)
            stopReason = nil
            recordingTask = Task { await record() }
        case .recording, .paused:
            finish(because: nil)
        default:
            break
        }
    }

    private func finish(because reason: String?) {
        guard isRecording else { return }
        stopReason = reason
        move(.finishing)
        Task { await recorder.finishRecording() }
    }

    /// iOS quita la cámara en segundo plano: se cierra el archivo antes para no perderlo.
    func appDidEnterBackground() { finish(because: "La grabación se detuvo al salir de la app.") }

    func handle(_ event: CaptureEvent) {
        if case .pressure(let policy) = event { pressure = policy }
        switch event {
        case .pressure(.warn): notice = "El iPhone está caliente."
        case .pressure(.stop): finish(because: "El iPhone está muy caliente: la grabación se detuvo.")
        case .pressure(.normal): break
        case .sessionStopped: move(.error("La cámara se detuvo."))
        case .sessionFailed: Task { await service.start() }
        case .zoomed(let factor): zoom = ZoomPlan.display(factor: factor, ultraWide: configuration.ultraWide)
        case .exposed(let bias):
            exposureBias = bias
            focusBias = 0
        case .frameRate(let fps): update { $0.fps = fps }
        case .subjectChanged: if !isFocusLocked { focus(at: CGPoint(x: 0.5, y: 0.5)) }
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

    func takePhoto() {
        guard isRecording else { return }
        Task {
            do {
                try await store.photoSaver(try await recorder.takePhoto())
                notice = "Foto guardada."
            } catch {
                notice = "No se pudo guardar la foto."
            }
        }
    }

    /// Mide el clip ya guardado. Se cancela al grabar de nuevo para no competir por el disco.
    private func measure(_ url: URL, fps: Int) {
        measureTask = Task {
            let result = try? await ClipValidator.validate(url: url, nominalFPS: Double(fps))
            if !Task.isCancelled { report = result }
        }
    }

    private func record() async {
        measureTask?.cancel()
        let url = store.newClipURL()
        var hasClip = false
        let fps = configuration.fps
        move(.recording)
        beginBackgroundTask()
        defer { endBackgroundTask() }
        let timer = Task {
            while !Task.isCancelled {
                seconds = await recorder.recordedSeconds()
                try? await Task.sleep(for: .milliseconds(200))
            }
        }
        do {
            let end = try await recorder.record(to: url, fps: fps)
            timer.cancel()
            move(.finishing)
            hasClip = true
            report = nil
            lastClip = url
            thumbnail = await Self.thumbnail(of: url)
            lastClip = try await store.save(url)
            if let reason = end.notice ?? stopReason { notice = reason }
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
        if hasClip, let lastClip { measure(lastClip, fps: fps) }
    }

    func retryPending() async {
        guard state == .ready, !isSaving else { return }
        isSaving = true
        defer { isSaving = false }
        for url in store.pending() {
            do { lastClip = try await store.save(url) } catch {
                notice = "No se pudo guardar. Revisa el permiso de Fotos en Ajustes."
            }
        }
        pendingCount = store.pending().count
    }

    /// Borra los clips que no se pudieron guardar. La interfaz pide confirmación antes.
    func discardPending() {
        guard state == .ready, !isSaving else { return }
        store.pending().forEach { try? FileManager.default.removeItem(at: $0) }
        pendingCount = store.pending().count
    }

    /// Tiempo extra para guardar el clip si la app pasa a segundo plano.
    private func beginBackgroundTask() {
        #if !CAPTURE_EXTENSION // Las extensiones no tienen `UIApplication.shared`.
        backgroundTask = UIApplication.shared.beginBackgroundTask { [weak self] in self?.endBackgroundTask() }
        #endif
    }

    private func endBackgroundTask() {
        #if !CAPTURE_EXTENSION
        guard backgroundTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTask)
        backgroundTask = .invalid
        #endif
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
