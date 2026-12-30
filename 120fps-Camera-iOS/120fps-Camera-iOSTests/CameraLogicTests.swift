import AVFoundation
import Foundation
import Testing
@testable import _20fps_Camera_iOS

struct CaptureStateTests {
    @Test func allowsTheRecordingCycle() {
        let cycle: [CaptureState] = [.ready, .starting, .recording, .paused, .recording, .finishing, .ready]
        for (from, to) in zip(cycle, cycle.dropFirst()) { #expect(from.canTransition(to: to), "\(from) → \(to)") }
    }

    @Test(arguments: [CaptureState.starting, .recording, .finishing, .requestingPermission, .denied])
    func cannotStartAnotherRecording(from state: CaptureState) {
        #expect(!state.canTransition(to: .starting))
    }

    @Test func recordingMustFinishBeforeBeingReady() {
        #expect(!CaptureState.recording.canTransition(to: .ready))
    }
}

struct ZoomPlanTests {
    @Test func cineUsesItsOwnRange() {
        let back = ZoomPlan(display: 6, isRecording: true, CameraConfiguration(isFront: false, ultraWide: false, mode: .cine))
        #expect(back.display == 3 && back.factor == 6 && !back.ultraWide)
        #expect(ZoomPlan(display: 0.5, isRecording: false, CameraConfiguration(isFront: false, ultraWide: false, mode: .cine)).factor == 2)
        #expect(ZoomPlan(display: 2, isRecording: false, CameraConfiguration(isFront: true, ultraWide: false, mode: .cine)).factor == 1)
    }

    /// La cámara dual virtual cambia de lente sola: el factor es el doble del zoom mostrado.
    @Test func photosZoomWithoutChangingCamera() {
        var photo = CameraConfiguration(mode: .photo)
        #expect(ZoomPlan.range(for: photo) == 0.5...10)
        #expect(ZoomPlan(display: 1, isRecording: false, photo) == ZoomPlan(ultraWide: false, factor: 2, display: 1))
        #expect(ZoomPlan(display: 0.5, isRecording: false, photo) == ZoomPlan(ultraWide: false, factor: 1, display: 0.5))
        photo.photoSize = .mp48
        #expect(ZoomPlan(display: 0.5, isRecording: false, photo).ultraWide)
        photo.photoSize = .mp12
        photo.portrait = true
        #expect(ZoomPlan.range(for: photo) == 1...3, "La profundidad existe entre 1× y 3×")
    }

    @Test func halfUsesTheUltraWideLens() {
        #expect(ZoomPlan(display: 0.5, isRecording: false, CameraConfiguration(isFront: false, ultraWide: false)) == ZoomPlan(ultraWide: true, factor: 1, display: 0.5))
    }

    @Test func twoUsesTheMainLens() {
        #expect(ZoomPlan(display: 2, isRecording: false, CameraConfiguration(isFront: false, ultraWide: true)) == ZoomPlan(ultraWide: false, factor: 2, display: 2))
    }

    @Test func lensDoesNotChangeWhileRecording() {
        #expect(ZoomPlan(display: 0.5, isRecording: true, CameraConfiguration(isFront: false, ultraWide: false)) == ZoomPlan(ultraWide: false, factor: 1, display: 1))
        #expect(ZoomPlan(display: 2, isRecording: true, CameraConfiguration(isFront: false, ultraWide: true)) == ZoomPlan(ultraWide: true, factor: 4, display: 2))
    }

    @Test func clampsToTheVideoRange() {
        #expect(ZoomPlan(display: 20, isRecording: false, CameraConfiguration(isFront: false, ultraWide: false)).display == 6)
        #expect(ZoomPlan(display: 0.5, isRecording: false, CameraConfiguration(isFront: true, ultraWide: false)) == ZoomPlan(ultraWide: false, factor: 1, display: 1))
    }
}

struct ClipStoreTests {
    private func store(saver: @escaping @Sendable (URL) async throws -> Void) throws -> ClipStore {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return ClipStore(pendingFolder: root.appending(path: "pending"), lastClip: root.appending(path: "last.mov"), saver: saver)
    }

    @Test func failedSaveKeepsTheClip() async throws {
        let store = try store { _ in throw CocoaError(.fileWriteNoPermission) }
        let url = store.newClipURL()
        try Data("clip".utf8).write(to: url)
        await #expect(throws: CocoaError.self) { try await store.save(url) }
        #expect(FileManager.default.fileExists(atPath: url.path))
        #expect(store.pending().map(\.lastPathComponent) == [url.lastPathComponent])
    }

    /// Carpeta de una sesión bloqueada con un clip y un archivo ajeno.
    private func lockedSession() throws -> URL {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("clip".utf8).write(to: folder.appending(path: "a.mov"))
        try Data("otro".utf8).write(to: folder.appending(path: "a.txt"))
        return folder
    }

    @Test func lockedClipsBecomePending() async throws {
        let store = try store { _ in }
        let folder = try lockedSession()
        var released: [URL] = []
        let count = await store.adopt([folder, .temporaryDirectory.appending(path: "no-existe")]) { released.append($0) }
        #expect(count == 1 && store.pending().count == 1)
        #expect(released == [folder])
    }

    @Test func aFailedMoveKeepsTheSession() async throws {
        let folder = try lockedSession()
        // Un archivo ocupa el lugar de la carpeta de pendientes: mover falla.
        let blocked = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try Data().write(to: blocked)
        let store = ClipStore(pendingFolder: blocked, lastClip: blocked.appendingPathExtension("mov"), saver: { _ in })
        var released: [URL] = []
        #expect(await store.adopt([folder]) { released.append($0) } == 0)
        #expect(released.isEmpty && FileManager.default.fileExists(atPath: folder.appending(path: "a.mov").path))
    }

    @Test func aClipAlreadyInPhotosIsNeverSavedTwice() async throws {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        // La carpeta de la copia local no existe: moverla falla después de guardar en Fotos.
        let store = ClipStore(pendingFolder: root.appending(path: "pending"), lastClip: root.appending(path: "no/last.mov"), saver: { _ in })
        let url = store.newClipURL()
        try Data("clip".utf8).write(to: url)
        #expect(try await store.save(url) == nil)
        #expect(store.pending().isEmpty)
    }

    @Test func aFailedPhotoStaysPendingUntilPhotosConfirms() async throws {
        var store = try store { _ in }
        store.photoSaver = { _ in throw CocoaError(.fileWriteNoPermission) }
        await #expect(throws: CocoaError.self) { try await store.savePhoto(PhotoCapture(data: Data("foto".utf8))) }
        let url = try #require(store.pending().first)
        #expect(ClipStore.isPhoto(url))
        store.photoSaver = { _ in }
        try await store.savePhoto(at: url)
        #expect(store.pending().isEmpty)
    }

    /// Foto Live con su video en un archivo temporal, como la entrega la cámara.
    private func livePhoto() throws -> PhotoCapture {
        let movie = URL.temporaryDirectory.appending(path: "\(UUID().uuidString).mov")
        try Data("video".utf8).write(to: movie)
        return PhotoCapture(data: Data("foto".utf8), livePhoto: movie)
    }

    private func files(_ store: ClipStore) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: store.pendingFolder.path).sorted()
    }

    @Test func aFailedLivePhotoKeepsBothFiles() async throws {
        var store = try store { _ in }
        store.photoSaver = { _ in throw CocoaError(.fileWriteNoPermission) }
        let photo = try livePhoto()
        await #expect(throws: CocoaError.self) { try await store.savePhoto(photo) }
        #expect(store.pending().count == 1, "El video Live no debe aparecer como clip suelto")
        let names = try files(store)
        #expect(names.count == 2 && Set(names.map { ($0 as NSString).deletingPathExtension }).count == 1)
    }

    @Test func aSavedLivePhotoRemovesBothFiles() async throws {
        var store = try store { _ in }
        let saved = AsyncStream<PhotoCapture>.makeStream()
        store.photoSaver = { saved.continuation.yield($0) }
        try await store.savePhoto(livePhoto())
        #expect(await saved.stream.first { _ in true }?.livePhoto != nil)
        #expect(try files(store).isEmpty)
    }

    @Test func aProxyIsStillAProxyWhenRetried() async throws {
        var store = try store { _ in }
        store.photoSaver = { _ in throw CocoaError(.fileWriteNoPermission) }
        await #expect(throws: CocoaError.self) { try await store.savePhoto(PhotoCapture(data: Data("foto".utf8), isProxy: true)) }
        let saved = AsyncStream<PhotoCapture>.makeStream()
        store.photoSaver = { saved.continuation.yield($0) }
        try await store.savePhoto(at: #require(store.pending().first))
        #expect(await saved.stream.first { _ in true }?.isProxy == true)
    }

    @Test func lockedLivePhotosKeepTheirPair() async throws {
        let store = try store { _ in }
        let folder = try lockedSession()
        for name in ["b.heic", "b.live"] { try Data(name.utf8).write(to: folder.appending(path: name)) }
        #expect(await store.adopt([folder]) { _ in } == 2)
        let photo = try #require(store.pending().first(where: ClipStore.isPhoto))
        #expect(FileManager.default.fileExists(atPath: photo.deletingPathExtension().appendingPathExtension("live").path))
    }

    @Test func discardRemovesCompanions() async throws {
        var store = try store { _ in }
        store.photoSaver = { _ in throw CocoaError(.fileWriteNoPermission) }
        try? await store.savePhoto(livePhoto())
        store.pending().forEach(store.remove)
        #expect(try files(store).isEmpty)
    }

    @Test func sharedSettingsFitInTheAppContext() throws {
        let largest = CameraConfiguration(resolution: .uhd4K, codec: .hevc, hdr: true, action: true, dual: true, pipCorner: .bottomTrailing, aperture: 2.8)
        #expect(try JSONEncoder().encode(largest).count < 4_096)
    }

    @Test func savedClipLeavesThePendingList() async throws {
        let store = try store { _ in }
        for text in ["primero", "segundo"] {
            let url = store.newClipURL()
            try Data(text.utf8).write(to: url)
            let saved = try #require(try await store.save(url))
            #expect(try String(contentsOf: saved, encoding: .utf8) == text)
        }
        #expect(store.pending().isEmpty)
    }
}

struct RecordingMetadataTests {
    @Test func highFrameRateAsksForNormalSpeed() throws {
        let item = try #require(RecordingMetadata.items(fps: 120).first)
        #expect(item.identifier == .quickTimeMetadataFullFrameRatePlaybackIntent)
        #expect((item as? AVMutableMetadataItem)?.value as? NSNumber == 1)
    }

    @Test func regularFrameRateNeedsNothing() {
        #expect(RecordingMetadata.items(fps: 60).isEmpty)
    }
}
