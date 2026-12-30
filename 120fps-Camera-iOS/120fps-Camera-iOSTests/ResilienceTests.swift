import AVFoundation
import Foundation
import Testing
@testable import _20fps_Camera_iOS

private let movie = URL(filePath: "/tmp/clip.mov")

private func captureError(_ code: AVError.Code, usable: Bool) -> Error {
    NSError(domain: AVFoundationErrorDomain, code: code.rawValue,
            userInfo: [AVErrorRecordingSuccessfullyFinishedKey: usable])
}

struct RecordingEndTests {
    @Test func userStopNeedsNoExplanation() throws {
        #expect(try RecordingEnd(url: movie, error: nil).notice == nil)
    }

    @Test(arguments: [
        (AVError.Code.diskFull, "Poco espacio: la grabación se detuvo."),
        (.maximumFileSizeReached, "Poco espacio: la grabación se detuvo."),
        (.sessionWasInterrupted, "La grabación se interrumpió."),
        (.unknown, "La grabación se detuvo."),
    ])
    func usableFileExplainsWhyItStopped(code: AVError.Code, notice: String) throws {
        #expect(try RecordingEnd(url: movie, error: captureError(code, usable: true)).notice == notice)
    }

    @Test func unusableFileIsAnError() {
        #expect(throws: NSError.self) { try RecordingEnd(url: movie, error: captureError(.unknown, usable: false)) }
    }
}

struct ThermalPolicyTests {
    @Test(arguments: [
        (AVCaptureDevice.SystemPressureState.Level.nominal, ThermalPolicy.normal),
        (.fair, .normal), (.serious, .warn), (.critical, .stop), (.shutdown, .stop),
    ])
    func reactsToPressure(level: AVCaptureDevice.SystemPressureState.Level, policy: ThermalPolicy) {
        #expect(ThermalPolicy(level) == policy)
    }
}

/// Grabador simulado: escribe un archivo y termina solo o cuando se le pide.
private actor FakeRecorder: ClipRecorder {
    private let systemNotice: String?
    private var waiting: CheckedContinuation<Void, Never>?
    private(set) var finishCalls = 0

    private let photoDelay: Duration

    init(endsAlone systemNotice: String? = nil, photoDelay: Duration = .zero) {
        self.systemNotice = systemNotice
        self.photoDelay = photoDelay
    }

    func record(to url: URL, fps: Int) async throws -> RecordingEnd {
        try Data("clip".utf8).write(to: url)
        if let systemNotice { return RecordingEnd(url: url, notice: systemNotice) }
        await withCheckedContinuation { continuation in
            if finishCalls > 0 { continuation.resume() } else { waiting = continuation }
        }
        return RecordingEnd(url: url, notice: nil)
    }

    func finishRecording() {
        finishCalls += 1
        waiting?.resume()
        waiting = nil
    }

    func recordedSeconds() -> Double { 0 }
    private(set) var photos = 0, burstPhotos = 0

    func takePhoto(burst: Bool) async throws -> PhotoCapture {
        if burst { burstPhotos += 1 } else { photos += 1 }
        await Task.yield()
        try await Task.sleep(for: photoDelay)
        return PhotoCapture(data: Data("foto".utf8))
    }
}

@MainActor
struct CameraModelResilienceTests {
    private func store(saver: @escaping @Sendable (URL) async throws -> Void = { _ in }) throws -> ClipStore {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return ClipStore(pendingFolder: root.appending(path: "pending"), lastClip: root.appending(path: "last.mov"), saver: saver)
    }

    private func startRecording(_ model: CameraModel) async {
        model.toggleRecording()
        while model.state != .recording { await Task.yield() }
    }

    private func expectSaved(_ model: CameraModel, _ store: ClipStore, notice: String) {
        #expect(model.state == .ready)
        #expect(model.lastClip == store.lastClip)
        #expect(store.pending().isEmpty)
        #expect(model.notice == notice)
    }

    @Test func recordingEndedByTheSystemIsSaved() async throws {
        let store = try store()
        let model = CameraModel(recorder: FakeRecorder(endsAlone: "La grabación se interrumpió."), store: store, state: .ready)
        model.toggleRecording()
        await model.recordingTask?.value
        expectSaved(model, store, notice: "La grabación se interrumpió.")
    }

    @Test func criticalHeatStopsAndSaves() async throws {
        let store = try store()
        let recorder = FakeRecorder()
        let model = CameraModel(recorder: recorder, store: store, state: .ready)
        await startRecording(model)
        model.handle(.pressure(.stop))
        await model.recordingTask?.value
        #expect(await recorder.finishCalls == 1)
        expectSaved(model, store, notice: "El iPhone está muy caliente: la grabación se detuvo.")
    }

    @Test func leavingTheAppStopsAndSaves() async throws {
        let store = try store()
        let model = CameraModel(recorder: FakeRecorder(), store: store, state: .ready)
        await startRecording(model)
        model.appDidEnterBackground()
        await model.recordingTask?.value
        expectSaved(model, store, notice: "La grabación se detuvo al salir de la app.")
    }

    @Test func warmPhoneOnlyWarns() async throws {
        let recorder = FakeRecorder()
        let model = CameraModel(recorder: recorder, store: try store(), state: .ready)
        await startRecording(model)
        model.handle(.pressure(.warn))
        #expect(model.state == .recording && model.notice == "El iPhone está caliente.")
        model.toggleRecording()
        await model.recordingTask?.value
        #expect(await recorder.finishCalls == 1)
    }

    @Test func criticalHeatBlocksRecordingUntilItCools() async throws {
        let model = CameraModel(recorder: FakeRecorder(endsAlone: "fin"), store: try store(), state: .ready)
        model.handle(.pressure(.stop))
        model.toggleRecording()
        #expect(model.state == .ready && model.recordingTask == nil)
        #expect(model.notice == "El iPhone está muy caliente. Espera a que se enfríe para grabar.")
        model.handle(.pressure(.normal))
        model.toggleRecording()
        await model.recordingTask?.value
        #expect(model.lastClip != nil)
    }

    @Test func failedSaveKeepsTheClipPending() async throws {
        let store = try store { _ in throw CocoaError(.fileWriteNoPermission) }
        let model = CameraModel(recorder: FakeRecorder(endsAlone: "La grabación se detuvo."), store: store, state: .ready)
        model.toggleRecording()
        await model.recordingTask?.value
        #expect(model.state == .ready && model.pendingCount == 1)
        #expect(model.notice == "No se guardó en Fotos. El clip quedó en la app.")
    }

    @Test func photoIsSavedWithoutStoppingTheRecording() async throws {
        let recorder = FakeRecorder()
        let saved = AsyncStream<Data>.makeStream()
        var store = try store()
        store.photoSaver = { saved.continuation.yield($0.data) }
        let model = CameraModel(recorder: recorder, store: store, state: .ready)
        await startRecording(model)
        model.takePhoto()
        #expect(await saved.stream.first { _ in true } == Data("foto".utf8))
        #expect(model.state == .recording)
        model.toggleRecording()
        await model.recordingTask?.value
    }

    @Test func discardRemovesOnlyPendingClips() async throws {
        let store = try store()
        try Data("guardado".utf8).write(to: store.lastClip)
        try Data("roto".utf8).write(to: store.newClipURL())
        let model = CameraModel(recorder: FakeRecorder(), store: store, state: .ready)
        model.discardPending()
        #expect(store.pending().isEmpty && model.pendingCount == 0)
        #expect(FileManager.default.fileExists(atPath: store.lastClip.path))
    }

    @Test func aSecondRetryDoesNotDuplicateTheClip() async throws {
        let saves = AsyncStream<Void>.makeStream()
        let store = try store { _ in
            saves.continuation.yield()
            try await Task.sleep(for: .milliseconds(50))
        }
        try Data("clip".utf8).write(to: store.newClipURL())
        let model = CameraModel(recorder: FakeRecorder(), store: store, state: .ready)
        async let first: Void = model.retryPending()
        async let second: Void = model.retryPending()
        _ = await (first, second)
        saves.continuation.finish()
        #expect(await saves.stream.reduce(0) { count, _ in count + 1 } == 1)
        #expect(!model.isSaving && model.pendingCount == 0)
    }

    @Test func lastClipIsAvailableAfterReopening() throws {
        let store = try store()
        try Data("clip".utf8).write(to: store.lastClip)
        #expect(CameraModel(store: store).lastClip == store.lastClip)
    }

    @Test func reopeningStartsOnTheMainLens() throws {
        let name = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(try JSONEncoder().encode(CameraConfiguration(fps: 60, ultraWide: true)), forKey: "configuration")
        let model = CameraModel(store: try store(), defaults: defaults)
        #expect(model.configuration == CameraConfiguration(fps: 60))
    }

    @Test func aStoppedSessionShowsAnError() throws {
        let model = CameraModel(recorder: FakeRecorder(), store: try store(), state: .ready)
        model.handle(.sessionStopped)
        #expect(model.state == .error("La cámara se detuvo."))
    }

    // En el iPhone estas dos pruebas moverían la cámara real.
    #if targetEnvironment(simulator)
    @Test func startRetriesAfterAnError() async throws {
        let model = CameraModel(recorder: FakeRecorder(), store: try store(), state: .error("falla"))
        await model.start()
        #expect(model.state == .ready)
    }

    @Test func recordingWaitsForTheSettingsToApply() async throws {
        let name = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let model = CameraModel(recorder: FakeRecorder(endsAlone: "fin"), store: try store(), state: .ready, defaults: defaults)
        model.update { $0.fps = 60 }
        model.toggleRecording()
        #expect(model.state == .ready && model.recordingTask == nil)
        while model.configuration.fps != 60 { await Task.yield() }
        model.toggleRecording()
        await model.recordingTask?.value
        #expect(model.lastClip != nil)
    }
    #endif

    @Test func oneBrokenClipDoesNotBlockTheOthers() async throws {
        let store = try store { url in
            if try Data(contentsOf: url) == Data("roto".utf8) { throw CocoaError(.fileReadCorruptFile) }
        }
        for text in ["roto", "bueno", "otro"] { try Data(text.utf8).write(to: store.newClipURL()) }
        let model = CameraModel(recorder: FakeRecorder(), store: store, state: .ready)
        await model.retryPending()
        #expect(store.pending().count == 1 && model.pendingCount == 1)
    }
}

/// Cambios de modo sobre el modelo, sin cámara.
@MainActor
struct CaptureModeTests {
    private func model(_ recorder: FakeRecorder, _ store: ClipStore? = nil) throws -> CameraModel {
        let name = UUID().uuidString
        let root = URL.temporaryDirectory.appending(path: name)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let store = store ?? ClipStore(pendingFolder: root.appending(path: "pending"), lastClip: root.appending(path: "last.mov"), saver: { _ in }, photoSaver: { _ in })
        return CameraModel(recorder: recorder, store: store, state: .ready, defaults: try #require(UserDefaults(suiteName: name)))
    }

    /// Los ajustes se aplican en una tarea; se espera a que terminen.
    private func settle(_ done: () -> Bool) async throws {
        for _ in 0..<200 where !done() { try await Task.sleep(for: .milliseconds(5)) }
        #expect(done())
    }

    #if targetEnvironment(simulator)
    @Test func turningDualOffRestoresTheFrameRate() async throws {
        let model = try model(FakeRecorder())
        model.toggleDual()
        try await settle { model.configuration.isDual }
        #expect(model.configuration.effective.fps == 60)
        try await Task.sleep(for: .milliseconds(20))
        model.toggleDual()
        try await settle { !model.configuration.isDual }
        #expect(model.configuration.effective.fps == 120)
    }

    @Test func leavingVideoTurnsDualOff() async throws {
        let model = try model(FakeRecorder())
        model.toggleDual()
        try await settle { model.configuration.isDual }
        try await Task.sleep(for: .milliseconds(20))
        model.setMode(.photo)
        try await settle { model.configuration.mode == .photo }
        #expect(!model.configuration.isDual)
    }

    private func change(_ model: CameraModel, _ action: () -> Void, until done: () -> Bool) async throws {
        action()
        try await settle(done)
        try await Task.sleep(for: .milliseconds(20))
    }

    /// La frontal elegida en FOTO no debe afectar al lente trasero de captura dual.
    @Test func dualChangesLensAfterUsingTheFrontCamera() async throws {
        let model = try model(FakeRecorder())
        try await change(model, { model.toggleDual() }) { model.configuration.isDual }
        try await change(model, { model.setMode(.photo) }) { model.configuration.mode == .photo }
        try await change(model, { model.flipCamera() }) { model.configuration.isFront }
        try await change(model, { model.setMode(.video) }) { model.configuration.isDual }
        try await change(model, { model.setZoom(0.5) }) { model.configuration.ultraWide }
        model.toggleRecording()
        try #require(model.state == .starting, "Un cambio de lente que no termina deja el botón sin respuesta")
        while model.state != .recording { await Task.yield() }
        model.toggleRecording()
        await model.recordingTask?.value
    }

    @Test func modeChangesWaitForThePhoto() async throws {
        let recorder = FakeRecorder(photoDelay: .milliseconds(100))
        let model = try model(recorder)
        try await change(model, { model.setMode(.photo) }) { model.configuration.mode == .photo }
        model.pressShutter()
        model.setMode(.video)
        try await Task.sleep(for: .milliseconds(30))
        #expect(model.configuration.mode == .photo)
        try await settle { model.configuration.mode == .video && model.notice == "Foto guardada." }
    }

    @Test func cineFormatDoesNotChangeVideo() async throws {
        let model = try model(FakeRecorder())
        try await change(model, { model.setMode(.cine) }) { model.isCine }
        try await change(model, { model.update { $0.setResolution(.uhd4K); $0.setHDR(true) } }) { model.configuration.effective.resolution == .uhd4K }
        #expect(model.configuration.effective.hdr)
        try await change(model, { model.setMode(.video) }) { !model.isCine }
        #expect(model.configuration.effective == CameraConfiguration(cineResolution: .uhd4K, cineHDR: true))
    }

    @Test func shutterTakesAPhotoInPhotoMode() async throws {
        let recorder = FakeRecorder()
        let model = try model(recorder)
        model.setMode(.photo)
        try await settle { model.configuration.mode == .photo && model.canTakePhoto }
        model.pressShutter()
        try await settle { model.notice == "Foto guardada." }
        #expect(model.state == .ready && model.recordingTask == nil)
    }
    #endif

    /// Modelo en FOTO con un reloj que avanza solo cuando la prueba lo pide.
    private func photoModel(_ recorder: FakeRecorder, store: ClipStore? = nil, timer: Int = 0) throws -> (model: CameraModel, tick: () -> Void) {
        let name = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: name))
        let root = URL.temporaryDirectory.appending(path: name)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let store = store ?? ClipStore(pendingFolder: root.appending(path: "pending"), lastClip: root.appending(path: "last.mov"), saver: { _ in }, photoSaver: { _ in })
        let (ticks, sink) = AsyncStream<Void>.makeStream()
        let model = CameraModel(recorder: recorder, store: store, state: .ready, defaults: defaults, mode: .photo) {
            for await _ in ticks { return }
        }
        model.setTimer(timer)
        return (model, { sink.yield() })
    }

    @Test func theTimerTakesOnePhoto() async throws {
        let recorder = FakeRecorder()
        let (model, tick) = try photoModel(recorder, timer: 3)
        model.pressShutter()
        #expect(model.countdown == 3)
        tick()
        try await settle { model.countdown == 2 }
        #expect(await recorder.photos == 0)
        tick(); tick()
        try await settle { model.notice == "Foto guardada." }
        #expect(await recorder.photos == 1 && model.countdown == nil)
    }

    @Test func theTimerCanBeCancelled() async throws {
        let cancellations: [(CameraModel) -> Void] = [
            { $0.pressShutter() }, { $0.setMode(.video) }, { $0.flipCamera() }, { $0.appDidEnterBackground() },
        ]
        for cancel in cancellations {
            let recorder = FakeRecorder()
            let (model, tick) = try photoModel(recorder, timer: 3)
            model.pressShutter()
            cancel(model)
            #expect(model.countdown == nil)
            for _ in 0..<4 { tick() }
            try await Task.sleep(for: .milliseconds(20))
            #expect(await recorder.photos == 0)
        }
    }

    @Test func theBurstStopsWhenReleasedAndSavesEverything() async throws {
        let recorder = FakeRecorder()
        let (model, _) = try photoModel(recorder)
        model.startBurst()
        try await settle { model.burstCount >= 3 }
        #expect(!model.dimsPreview, "En ráfaga se debe poder seguir al sujeto")
        model.endBurst()
        #expect(!model.dimsPreview, "Tampoco mientras se guarda")
        try await settle { !model.isTakingPhoto }
        let taken = await recorder.burstPhotos
        #expect(model.burstCount == taken && model.pendingCount == 0)
        #expect(model.notice == "\(taken) fotos guardadas.")
        try await Task.sleep(for: .milliseconds(20))
        #expect(await recorder.burstPhotos == taken)
    }

    @Test func aBurstThatCannotBeSavedStaysPending() async throws {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        let store = ClipStore(pendingFolder: root.appending(path: "pending"), lastClip: root.appending(path: "last.mov"), saver: { _ in },
                              photoSaver: { _ in throw CocoaError(.fileWriteNoPermission) })
        let (model, _) = try photoModel(FakeRecorder(), store: store)
        model.startBurst()
        try await settle { model.burstCount >= 2 }
        model.endBurst()
        try await settle { !model.isTakingPhoto }
        #expect(store.pending().count == model.burstCount && model.pendingCount == model.burstCount)
    }

    @Test func dualAndModesAreIgnoredWhileRecording() async throws {
        let recorder = FakeRecorder()
        let model = try model(recorder)
        model.toggleRecording()
        while model.state != .recording { await Task.yield() }
        model.toggleDual()
        model.setMode(.photo)
        try await Task.sleep(for: .milliseconds(20))
        #expect(!model.configuration.dual && model.configuration.mode == .video)
        model.toggleRecording()
        await model.recordingTask?.value
    }
}
