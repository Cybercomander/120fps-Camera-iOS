import Testing
@testable import _20fps_Camera_iOS

struct ClipValidatorTests {
    @Test func perfectClip() {
        let report = ClipValidator.analyze(timestamps: (0..<1200).map { Double($0) / 120 }, nominalFPS: 120)
        #expect(abs(report.effectiveFPS - 120) < 0.01)
        #expect(report.droppedFrames == 0)
        #expect(abs(report.longestGap - 1.0 / 120) < 0.0001)
    }

    @Test func oneMissingFrame() {
        let timestamps = (0..<1200).filter { $0 != 600 }.map { Double($0) / 120 }
        #expect(ClipValidator.analyze(timestamps: timestamps, nominalFPS: 120).droppedFrames == 1)
    }

    /// Los fotogramas B llegan en orden de decodificación, no de presentación.
    @Test func unorderedTimestamps() {
        let timestamps = (0..<120).map { Double($0) / 120 }.shuffled()
        #expect(ClipValidator.analyze(timestamps: timestamps, nominalFPS: 120).droppedFrames == 0)
    }

    @Test func emptyClip() {
        #expect(ClipValidator.analyze(timestamps: [], nominalFPS: 120).effectiveFPS == 0)
    }
}
