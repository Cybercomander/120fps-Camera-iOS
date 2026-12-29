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

    init(endsAlone systemNotice: String? = nil) { self.systemNotice = systemNotice }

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
    func takePhoto() throws -> Data { Data("foto".utf8) }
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
        store.photoSaver = { saved.continuation.yield($0) }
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
