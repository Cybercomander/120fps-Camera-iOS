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
    @Test func halfUsesTheUltraWideLens() {
        #expect(ZoomPlan(display: 0.5, isRecording: false, ultraWide: false, isFront: false) == ZoomPlan(ultraWide: true, factor: 1, display: 0.5))
    }

    @Test func twoUsesTheMainLens() {
        #expect(ZoomPlan(display: 2, isRecording: false, ultraWide: true, isFront: false) == ZoomPlan(ultraWide: false, factor: 2, display: 2))
    }

    @Test func lensDoesNotChangeWhileRecording() {
        #expect(ZoomPlan(display: 0.5, isRecording: true, ultraWide: false, isFront: false) == ZoomPlan(ultraWide: false, factor: 1, display: 1))
        #expect(ZoomPlan(display: 2, isRecording: true, ultraWide: true, isFront: false) == ZoomPlan(ultraWide: true, factor: 4, display: 2))
    }

    @Test func clampsToTheVideoRange() {
        #expect(ZoomPlan(display: 20, isRecording: false, ultraWide: false, isFront: false).display == 6)
        #expect(ZoomPlan(display: 0.5, isRecording: false, ultraWide: false, isFront: true) == ZoomPlan(ultraWide: false, factor: 1, display: 1))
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

    @Test func savedClipLeavesThePendingList() async throws {
        let store = try store { _ in }
        for text in ["primero", "segundo"] {
            let url = store.newClipURL()
            try Data(text.utf8).write(to: url)
            let saved = try await store.save(url)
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
