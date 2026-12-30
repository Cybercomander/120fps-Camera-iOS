import AppIntents
import AVFoundation
import LockedCameraCapture
import Photos
import SwiftUI

/// Estado observable de la interfaz. Patrón Observador sobre el motor de captura activo.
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
    private var suggestsLandscape = false
    private(set) var subjects: [Subject] = []
    /// Página de un código QR a la vista.
    private(set) var link: URL?
    private var linkTask: Task<Void, Never>?
    var notice: String?

    let service = CaptureService()
    /// Capa de la cámara principal en pantalla: la de una cámara o la trasera de captura dual.
    @ObservationIgnored private lazy var singleLayer = AVCaptureVideoPreviewLayer(session: service.session)
    var previewLayer: AVCaptureVideoPreviewLayer { Self.usesDual(configuration) ? dualService.backLayer : singleLayer }
    @ObservationIgnored private(set) lazy var dualService = DualCaptureService(eventSink: service.eventSink)
    private let injectedRecorder: (any ClipRecorder)?
    private(set) var isTakingPhoto = false
    /// Última foto, mientras sea más reciente que el último video.
    private(set) var lastPhoto: UIImage?
    private let store: ClipStore
    private let defaults: UserDefaults
    private(set) var isSaving = false
    private(set) var recordingTask: Task<Void, Never>?
    private var measureTask: Task<Void, Never>?
    private var eventsTask: Task<Void, Never>?
    private var stopReason: String?
    private var pressure = ThermalPolicy.normal
    /// Termina cuando la cámara deja de tomar fotos, para no cambiarla a la mitad.
    private var photoTask: Task<Void, Never>?
    /// Segundos que faltan del temporizador; sin valor si no está contando.
    private(set) var countdown: Int?
    private var countdownTask: Task<Void, Never>?
    private let tick: @Sendable () async throws -> Void
    private let locate: () async -> Bool
    private(set) var isBursting = false
    private(set) var burstCount = 0
    private static let burstLimit = 100
    private var formats: [FormatDescriptor] = []
    private var isApplying = false
    /// Cambios pedidos mientras se aplicaba otro; se aplican juntos al terminar.
    private var queued: [(inout CameraConfiguration) -> Void] = []
    private static let configurationKey = "configuration"

    var isRecording: Bool { state == .recording || state == .paused }
    /// Motor activo. Solo uno usa las cámaras a la vez.
    private var engine: any CameraEngine { Self.usesDual(configuration) ? dualService : service }
    private var recorder: any ClipRecorder { injectedRecorder ?? engine }
    private static func usesDual(_ configuration: CameraConfiguration) -> Bool { configuration.isDual && DualCaptureService.isSupported }
    var controls: [CameraControl] {
        CameraControl.controls(for: configuration.mode, isFront: configuration.effective.isFront, isPortrait: configuration.portrait)
    }
    var isCine: Bool { configuration.mode == .cine }
    var zoomRange: ClosedRange<Double> { ZoomPlan.range(for: configuration) }
    /// La vista previa se oscurece un instante al tomar una foto. En ráfaga no, para poder seguir al sujeto.
    var dimsPreview: Bool { isTakingPhoto && !isRecording && !isBursting && burstCount == 0 }
    var canTakePhoto: Bool { !isTakingPhoto && (isRecording || (state == .ready && !isApplying && (configuration.mode == .photo || configuration.isDual))) }

    init(recorder: (any ClipRecorder)? = nil, store: ClipStore = .photos, state: CaptureState = .requestingPermission,
         defaults: UserDefaults = .standard, mode: CaptureMode = .video,
         tick: @escaping @Sendable () async throws -> Void = { try await Task.sleep(for: .seconds(1)) },
         locate: @escaping () async -> Bool = { await LocationProvider.shared.start() }) {
        self.tick = tick
        self.locate = locate
        injectedRecorder = recorder
        self.store = store
        self.state = state
        self.defaults = defaults
        configuration = defaults.data(forKey: Self.configurationKey)
            .flatMap { try? JSONDecoder().decode(CameraConfiguration.self, from: $0) } ?? CameraConfiguration()
        configuration.ultraWide = false // El zoom siempre inicia en 1×, que usa el lente principal.
        configuration.mode = mode
        configuration.kind = .normal
        configuration.portrait = false
        if FileManager.default.fileExists(atPath: store.lastClip.path) { lastClip = store.lastClip }
    }

    // MARK: - Arranque

    /// Enciende la cámara al abrir la app y la recupera al volver o tras un error.
    func start() async {
        guard !isApplying else { return }
        #if targetEnvironment(simulator)
        if state == .ready { return } // Sin cámara, encender la sesión tarda y bloquea los controles.
        #endif
        isApplying = true
        defer {
            isApplying = false
            applyQueued()
        }
        switch state {
        case .requestingPermission, .denied, .error: break
        case .ready:
            await resumeLocation()
            return await engine.start()
        default: return
        }
        await readSharedSettings()
        #if targetEnvironment(simulator)
        move(.ready)
        #else
        guard await AVCaptureDevice.requestAccess(for: .video) else { return move(.denied) }
        if await !AVCaptureDevice.requestAccess(for: .audio) { notice = "Sin micrófono: se graba sin audio." }
        formats = await service.formats()
        do {
            do { try await apply(configuration) } catch where configuration.isDual {
                // Sin esto, una captura dual guardada que ya no funciona impediría abrir la cámara.
                configuration.dual = false
                notice = error.localizedDescription
                try await apply(configuration)
            }
            await engine.start()
            move(.ready)
            if eventsTask == nil { eventsTask = Task { for await event in service.events { handle(event) } } }
        } catch {
            move(.error(error.localizedDescription))
        }
        pendingCount = store.pending().count
        if pendingCount > 0 { notice = "Hay videos o fotos sin guardar. Toca la miniatura." }
        #if !CAPTURE_EXTENSION
        // Con el iPhone bloqueado no se puede pedir el permiso: se pide desde la primera vez que se abre la app.
        if state == .ready { _ = await PHPhotoLibrary.requestAuthorization(for: .addOnly) }
        #endif
        #endif
        if state == .ready { await resumeLocation() }
        if thumbnail == nil, let lastClip { thumbnail = await Self.thumbnail(of: lastClip) }
    }

    // MARK: - Ajustes

    /// En el simulador no hay formatos, así que todo se muestra disponible.
    func isAvailable(_ change: (inout CameraConfiguration) -> Void) -> Bool {
        var candidate = configuration
        change(&candidate)
        guard !candidate.isDual else { return candidate.effective == configuration.effective }
        return formats.isEmpty || FormatSelector.best(for: candidate.effective, in: formats) != nil
    }

    /// Una resolución está disponible si la admite algún fps: al elegirla, los fps se ajustan con aviso.
    func isAvailable(_ resolution: CameraConfiguration.Resolution) -> Bool {
        if configuration.isDual { return resolution == .hd1080 }
        if isCine { return resolution != .hd720 && isAvailable { $0.setResolution(resolution) } }
        return isAvailable { $0.resolution = resolution; $0.fps = 30; $0.action = false }
    }

    var isDualAvailable: Bool {
        formats.isEmpty || (DualCaptureService.isSupported && FormatSelector.dualPair(for: configuration, in: formats) != nil)
    }

    func setFrameRate(_ fps: Int) { update { $0.setFPS(fps) } }

    func setMode(_ mode: CaptureMode) {
        guard state == .ready, !isApplying, mode != configuration.mode else { return }
        if mode == .cine, configuration.fps > 30 { notice = "CINE graba hasta 30 fps." }
        zoom = 1
        update { $0.mode = mode; $0.ultraWide = false }
    }

    func toggleDual() {
        guard state == .ready, !isApplying else { return }
        guard configuration.mode == .video else {
            notice = "Captura dual está en el modo VIDEO."
            return
        }
        guard isDualAvailable else {
            notice = "Este iPhone no puede usar dos cámaras a la vez."
            return
        }
        if !configuration.isDual { notice = "Captura dual graba en 1080p a 60 fps." }
        zoom = 1
        update { $0.dual = !$0.isDual; $0.kind = .normal; $0.isFront = false; $0.ultraWide = false }
    }

    /// Motivo por el que FORMATO no se puede cambiar; sin valor si se puede.
    var fixedFormat: String? {
        guard configuration.mode == .video else { return nil }
        return switch configuration.kind {
        case .slow: "Cámara lenta graba en 1080p. Los fps se eligen en TIPO."
        case .spatial: "El video espacial graba en 1080p a 30 fps."
        default: nil
        }
    }

    func setKind(_ kind: VideoKind) {
        guard state == .ready, !isApplying, configuration.mode == .video, kind != configuration.kind else { return }
        if kind != .normal, configuration.dual { notice = "Captura dual se apagó: solo graba video normal." }
        if kind == .spatial { notice = "Gira el iPhone en horizontal para grabar en espacial." }
        zoom = 1
        update { $0.kind = kind; $0.dual = false; $0.ultraWide = false }
    }

    /// Se puede mover también mientras se graba.
    func setCorner(_ corner: PiPCorner) {
        configuration.pipCorner = corner
        save()
        if Self.usesDual(configuration) { Task { await dualService.setCorner(corner) } }
    }

    // MARK: - Ajustes de FOTO

    /// Encuadre horizontal de la cámara frontal con el iPhone en vertical.
    var isLandscapeFrame: Bool {
        configuration.mode == .photo && configuration.isFront && !configuration.portrait
            && (configuration.framing == .landscape || (configuration.framing == .auto && suggestsLandscape))
    }

    func setFraming(_ framing: FrontFraming) {
        zoom = 1
        suggestsLandscape = false
        update { $0.framing = framing }
    }

    var isMacroAvailable: Bool { configuration.usesDualLens && !configuration.portrait }

    func toggleMacro() {
        guard isMacroAvailable else {
            notice = configuration.portrait ? "Macro no está disponible con Retrato." : "Macro no está disponible con 48 MP."
            return
        }
        update { $0.macro.toggle() }
    }

    /// Apertura simulada del modo actual.
    var aperture: Float? { configuration.mode == .photo ? configuration.portraitAperture : configuration.aperture }

    func setAperture(_ aperture: Float) {
        guard state == .ready else { return }
        guard isCine else { return update { $0.portraitAperture = aperture } }
        configuration.aperture = aperture
        save()
        Task { await service.setAperture(aperture) }
    }

    /// La app comparte cada cambio con la extensión, que no puede leer `UserDefaults`.
    private func save() {
        defaults.set(try? JSONEncoder().encode(configuration), forKey: Self.configurationKey)
        #if !CAPTURE_EXTENSION
        guard injectedRecorder == nil else { return }
        let shared = configuration
        Task { try? await OpenCameraIntent.updateAppContext(shared) }
        #endif
    }

    private func readSharedSettings() async {
        #if CAPTURE_EXTENSION
        guard state == .requestingPermission, var shared = try? await OpenCameraIntent.appContext else { return }
        shared.mode = .video
        shared.ultraWide = false
        shared.kind = .normal
        shared.portrait = false
        configuration = shared
        #endif
    }

    /// Recupera los videos grabados con el iPhone bloqueado que no llegaron a Fotos.
    func adoptLockedClips() async {
        #if !CAPTURE_EXTENSION && !targetEnvironment(simulator)
        let manager = LockedCameraCaptureManager.shared
        // Sin la cámara lista no se puede guardar; se intenta de nuevo al estarlo.
        guard state == .ready, !isApplying else { return }
        guard await store.adopt(manager.sessionContentURLs, release: { try await manager.invalidateSessionContent(at: $0) }) > 0 else { return }
        await retryPending()
        #endif
    }

    /// iOS puede entregar una sesión bloqueada después de abrir la app. Patrón Observador.
    func watchLockedClips() async {
        #if !CAPTURE_EXTENSION && !targetEnvironment(simulator)
        for await _ in LockedCameraCaptureManager.shared.sessionContentUpdates { await adoptLockedClips() }
        #endif
    }

    func update(_ change: @escaping (inout CameraConfiguration) -> Void) {
        guard state == .ready else { return }
        guard !isApplying else { return queued.append(change) }
        apply([change])
    }

    private func applyQueued() {
        guard !isApplying else { return }
        let changes = queued
        queued = []
        if state == .ready, !changes.isEmpty { apply(changes) }
    }

    private func apply(_ changes: [(inout CameraConfiguration) -> Void]) {
        cancelCountdown()
        endBurst()
        isApplying = true
        // Cada cambio pasa por las reglas en su orden, para que gane el último.
        let requested = changes.reduce(configuration) { previous, change in
            var next = previous
            change(&next)
            guard next.mode == .photo else { return next }
            let result = PhotoRules.resolve(next, from: previous)
            if let message = result.notice { notice = message }
            return result.configuration
        }
        Task {
            // Cambiar las entradas a mitad de una foto la cancelaría o cerraría la app.
            await photoTask?.value
            do {
                try await apply(requested)
                isApplying = false
                setZoom(zoom) // El zoom pudo cruzar a otro lente mientras se aplicaba el cambio.
            } catch {
                isApplying = false
                zoom = configuration.ultraWide ? zoom : max(zoom, 1)
                notice = error.localizedDescription
            }
            applyQueued()
        }
    }

    /// La esquina, la apertura y el temporizador cambian sin reconfigurar la cámara: se conserva su valor más reciente.
    private func adopt(_ next: CameraConfiguration) {
        let current = configuration
        configuration = next
        (configuration.pipCorner, configuration.aperture, configuration.timer) = (current.pipCorner, current.aperture, current.timer)
    }

    private func apply(_ requested: CameraConfiguration) async throws {
        var requested = requested
        if requested.effective.isFront || requested.usesDualLens { requested.ultraWide = false }
        #if targetEnvironment(simulator)
        adopt(requested)
        #else
        let previous = engine
        let next: any CameraEngine = Self.usesDual(requested) ? dualService : service
        let isSwitching = Self.usesDual(requested) != Self.usesDual(configuration)
        if isSwitching { await previous.stop() }
        do {
            let result = try await next.apply(requested.effective)
            // En los demás modos se guarda lo que pidió el usuario, no los valores fijos del modo.
            adopt(requested == requested.effective ? result.configuration : requested)
            if let message = result.notice { notice = message }
        } catch {
            // La cámara vuelve a como estaba.
            if state == .ready {
                _ = try? await previous.apply(configuration.effective)
                if isSwitching { await previous.start() }
                await previous.setZoom(plan(zoom).factor)
            }
            throw error
        }
        if isSwitching, state == .ready { await next.start() }
        await next.setZoom(plan(zoom).factor)
        isFocusLocked = false
        focusBias = 0
        // En CINE el enfoque automático ya sigue a los sujetos.
        if !isCine { await next.focus(at: CGPoint(x: 0.5, y: 0.5), locked: false) }
        await next.setExposureBias(exposureBias)
        await next.setTorch(torch)
        #endif
        save()
    }

    private func plan(_ display: Double) -> ZoomPlan {
        ZoomPlan(display: display, isRecording: isRecording, configuration)
    }

    func toggleAction() {
        guard configuration.mode == .video, !configuration.isDual, configuration.kind == .normal else {
            notice = "Acción no está disponible en \(configuration.isDual ? "captura dual" : configuration.kind.title)."
            return
        }
        let enable = !configuration.action
        guard !enable || isAvailable({ $0.action = true }) else {
            notice = "Acción no admite \(configuration.fps) fps. Cambia a 60 fps."
            return
        }
        update { $0.action = enable }
    }

    func flipCamera() {
        guard !configuration.isDual else {
            notice = "Captura dual ya usa ambas cámaras."
            return
        }
        guard !configuration.isSpatial else {
            notice = "El video espacial usa los dos lentes traseros."
            return
        }
        zoom = 1
        update { $0.isFront.toggle(); $0.ultraWide = false }
    }

    func setZoom(_ display: Double) {
        let plan = plan(display)
        zoom = plan.display
        if plan.ultraWide != configuration.ultraWide {
            // El zoom más reciente se vuelve a aplicar al terminar el cambio en curso.
            if !isApplying { update { $0.ultraWide = plan.ultraWide } }
        } else {
            Task { await engine.setZoom(plan.factor) }
        }
    }

    func cycleTorch() {
        guard !configuration.effective.isFront else {
            notice = "La cámara frontal no tiene flash."
            return
        }
        torch = switch torch { case .off: .auto case .auto: .on default: .off }
        Task { await engine.setTorch(torch) }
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
        Task { await engine.setExposureBias(total) }
    }

    func focus(at point: CGPoint, locked: Bool = false) {
        isFocusLocked = locked
        setFocusBias(0)
        Task { await engine.focus(at: point, locked: locked) }
    }

    // MARK: - Grabación

    /// Botón principal, en pantalla y físico.
    func pressShutter() {
        if configuration.mode == .photo { startCountdown() } else { toggleRecording() }
    }

    func toggleRecording() {
        switch state {
        case .ready:
            // Grabar a mitad de un cambio anotaría los fps anteriores y omitiría la marca de velocidad normal.
            guard !isApplying else { return }
            guard pressure != .stop else {
                notice = "El iPhone está muy caliente. Espera a que se enfríe para grabar."
                return
            }
            guard !configuration.isSpatial || ![.portrait, .upsideDown].contains(Horizon.shared.turn) else {
                notice = "Gira el iPhone en horizontal."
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
    func appDidEnterBackground() {
        cancelCountdown()
        endBurst()
        LocationProvider.shared.stop()
        finish(because: "La grabación se detuvo al salir de la app.")
    }

    func handle(_ event: CaptureEvent) {
        if case .pressure(let policy) = event { pressure = policy }
        switch event {
        case .pressure(.warn): notice = "El iPhone está caliente."
        case .pressure(.stop): finish(because: "El iPhone está muy caliente: la grabación se detuvo.")
        case .pressure(.normal): break
        case .sessionStopped: move(.error("La cámara se detuvo."))
        case .sessionFailed: Task { await engine.start() }
        case .zoomed(let factor): zoom = ZoomPlan.display(factor: factor, ultraWide: configuration.ultraWide || configuration.usesDualLens)
        case .exposed(let bias):
            exposureBias = bias
            focusBias = 0
        case .frameRate(let fps): setFrameRate(fps)
        case .subjects(let next): subjects = isCine ? next : []
        case .code(let text): show(LinkFilter.url(from: text))
        case .lensIsDirty: if !isRecording { notice = "Limpia el lente de la cámara." }
        case .hint(let text): if notice == nil { notice = text }
        case .framed(let isLandscape, let zoom):
            guard configuration.framing == .auto else { return }
            suggestsLandscape = isLandscape
            setZoom(zoom)
        case .subjectChanged: if !isFocusLocked, !isCine { focus(at: CGPoint(x: 0.5, y: 0.5)) }
        }
    }

    /// El enlace desaparece dos segundos después de perder de vista el código.
    private func show(_ url: URL?) {
        guard let url, configuration.mode == .photo else { return }
        if link != url { link = url }
        linkTask?.cancel()
        linkTask = Task {
            try? await Task.sleep(for: .seconds(2))
            if !Task.isCancelled { link = nil }
        }
    }

    /// Enfoca el punto tocado en la vista previa; en CINE, un toque sobre un sujeto lo sigue.
    func focus(at point: CGPoint, inPreview location: CGPoint, locked: Bool) {
        if isCine, !locked, let subject = Subject.touched(at: location, in: subjects.map { ($0, area(of: $0)) }) {
            track(subject)
        } else {
            focus(at: point, locked: locked)
        }
    }

    /// Recuadro del sujeto en la vista previa, con el tamaño mínimo para tocarlo.
    func area(of subject: Subject) -> CGRect {
        let area = previewLayer.layerRectConverted(fromMetadataOutputRect: subject.area)
        return area.insetBy(dx: min(0, (area.width - 44) / 2), dy: min(0, (area.height - 44) / 2))
    }

    func track(_ subject: Subject) {
        isFocusLocked = false
        Task { await service.track(subject.id) }
    }

    // MARK: - Ubicación

    /// Devuelve si quedó encendida: sin permiso regresa a apagada.
    func setLocation(_ isOn: Bool) async -> Bool {
        let isAllowed = isOn ? await locate() : false
        if !isAllowed { LocationProvider.shared.stop() }
        update { $0.location = isAllowed }
        return isAllowed
    }

    /// El permiso pudo caducar («Permitir una vez») o quitarse en Ajustes: se pide de nuevo o se apaga con aviso.
    func resumeLocation() async {
        guard configuration.location else { return }
        #if CAPTURE_EXTENSION
        LocationProvider.shared.resume() // Con el iPhone bloqueado no se puede pedir el permiso.
        #else
        guard await !locate() else { return }
        configuration.location = false
        save()
        notice = "Ubicación se apagó: falta el permiso."
        #endif
    }

    func togglePause() {
        if state == .recording {
            move(.paused)
            Task { await engine.pause() }
        } else if state == .paused {
            move(.recording)
            Task { await engine.resume() }
        }
    }

    // MARK: - Temporizador y ráfaga

    func setTimer(_ seconds: Int) {
        cancelCountdown()
        configuration.timer = seconds
        save()
    }

    /// Sin temporizador toma la foto de inmediato. Durante la cuenta, otro toque la cancela.
    private func startCountdown() {
        guard countdown == nil else { return cancelCountdown() }
        guard configuration.timer > 0 else { return takePhoto() }
        guard canTakePhoto else { return }
        countdown = configuration.timer
        countdownTask = Task {
            while let left = countdown, left > 0 {
                try? await tick()
                if Task.isCancelled { return }
                countdown = left - 1
            }
            // La cuenta pudo cancelarse antes de que esta tarea empezara.
            guard !Task.isCancelled else { return }
            countdown = nil
            takePhoto()
        }
    }

    private func cancelCountdown() {
        countdownTask?.cancel()
        countdown = nil
    }

    /// Toma una foto tras otra hasta `endBurst`. Cada una se escribe en pendientes al llegar, para no acumular memoria,
    /// y se envía a Fotos al final, para no frenar las siguientes.
    func startBurst() {
        guard configuration.mode == .photo, canTakePhoto, countdown == nil else { return }
        (isTakingPhoto, isBursting, burstCount) = (true, true, 0)
        let capture = Task { [recorder] in
            var files: [URL] = []
            var last: PhotoCapture?
            while isBursting, files.count < Self.burstLimit {
                guard let photo = try? await recorder.takePhoto(burst: true), let file = try? store.store(photo) else { break }
                files.append(file)
                last = photo
                burstCount = files.count
            }
            isBursting = false
            return (files, last)
        }
        photoTask = Task { _ = await capture.value }
        Task {
            let endBackgroundTime = backgroundTime()
            defer { endBackgroundTime() }
            defer { isTakingPhoto = false }
            let (files, last) = await capture.value
            guard let last else {
                notice = "No se pudo tomar la foto."
                return
            }
            await show(last)
            var failed = false
            for file in files { do { try await store.savePhoto(at: file) } catch { failed = true } }
            pendingCount = store.pending().count
            notice = failed ? "No se guardó todo en Fotos. Lo que falta quedó en la app."
                : files.count == 1 ? "Foto guardada." : "\(files.count) fotos guardadas."
        }
    }

    func endBurst() { isBursting = false }

    private func show(_ photo: PhotoCapture) async {
        lastPhoto = UIImage(data: photo.data)
        if !isRecording, let small = await lastPhoto?.byPreparingThumbnail(ofSize: CGSize(width: 200, height: 200)) { thumbnail = small }
    }

    func takePhoto() {
        guard canTakePhoto else { return }
        (isTakingPhoto, burstCount) = (true, 0)
        let capture = Task { [recorder] in try await recorder.takePhoto() }
        photoTask = Task { _ = try? await capture.value }
        Task {
            let endBackgroundTime = backgroundTime()
            defer { endBackgroundTime() }
            defer { isTakingPhoto = false }
            guard let photo = try? await capture.value else {
                notice = "No se pudo tomar la foto."
                return
            }
            do {
                try await store.savePhoto(photo)
                await show(photo)
                notice = photo.notice ?? "Foto guardada."
            } catch {
                if !isRecording { pendingCount = store.pending().count }
                notice = "No se guardó en Fotos. La foto quedó en la app."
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
        let fps = configuration.effective.fps
        move(.recording)
        let endBackgroundTime = backgroundTime()
        defer { endBackgroundTime() }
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
            lastPhoto = nil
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
        // Con fps automáticos la frecuencia varía a propósito: medirla mostraría pérdidas que no existen.
        if hasClip, let lastClip, !configuration.variesFrameRate { measure(lastClip, fps: fps) }
    }

    func retryPending() async {
        guard state == .ready, !isSaving, !isTakingPhoto else { return }
        isSaving = true
        defer { isSaving = false }
        for url in store.pending() {
            do {
                if ClipStore.isPhoto(url) { try await store.savePhoto(at: url) } else { lastClip = try await store.save(url) }
            } catch {
                notice = "No se pudo guardar. Revisa el permiso de Fotos en Ajustes."
            }
        }
        pendingCount = store.pending().count
    }

    /// Borra los videos y fotos que no se pudieron guardar. La interfaz pide confirmación antes.
    func discardPending() {
        guard state == .ready, !isSaving, !isTakingPhoto else { return }
        store.pending().forEach(store.remove)
        pendingCount = store.pending().count
    }

    /// Tiempo extra para guardar si la app pasa a segundo plano. Devuelve cómo terminarlo.
    private func backgroundTime() -> () -> Void {
        #if CAPTURE_EXTENSION // Las extensiones no tienen `UIApplication.shared`.
        return {}
        #else
        var id = UIBackgroundTaskIdentifier.invalid
        let end = {
            UIApplication.shared.endBackgroundTask(id)
            id = .invalid
        }
        id = UIApplication.shared.beginBackgroundTask(expirationHandler: end)
        return end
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
