import AVFoundation
import Foundation
import Testing
@testable import _20fps_Camera_iOS

struct TimelapseClockTests {
    private func frame(_ index: Int, fps: Int32 = 30) -> CMTime { CMTime(value: CMTimeValue(index), timescale: fps) + CMTime(value: 777, timescale: 1) }

    @Test func fifteenTimesFasterKeepsOneFrameEveryHalfSecond() {
        var clock = TimelapseClock(speed: 15)
        let kept = (0..<900).compactMap { clock.position(of: frame($0)) }
        #expect(kept == (0..<60).map { CMTime(value: $0, timescale: 30) })
        #expect(abs(clock.seconds - 30) < 0.05)
    }

    @Test func aPauseLeavesNoGap() {
        var clock = TimelapseClock(speed: 15)
        var kept = (0..<60).compactMap { clock.position(of: frame($0)) }
        clock.pause(at: frame(60))
        #expect(clock.position(of: frame(90)) == nil)
        clock.resume(at: frame(3_000))
        kept += (3_001..<3_061).compactMap { clock.position(of: frame($0)) }
        #expect(kept.map(\.value) == Array(0..<Int64(kept.count)) && kept.count == 8)
        #expect(abs(clock.seconds - 4) < 0.1)
    }

    @Test func repeatedAndLateFramesAreIgnored() {
        var clock = TimelapseClock(speed: 30)
        #expect(clock.position(of: frame(0)) != nil)
        #expect(clock.position(of: frame(0)) == nil)
        #expect(clock.position(of: frame(60)) != nil)
        #expect(clock.position(of: frame(45)) == nil)
    }
}

struct TimelapseRecorderTests {
    private func buffer() throws -> CVPixelBuffer {
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(nil, 320, 240, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
                            [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &buffer)
        return try #require(buffer)
    }

    @Test func anInterruptionDeliversAValidFile() async throws {
        let url = URL.temporaryDirectory.appending(path: "\(UUID().uuidString).mov")
        defer { try? FileManager.default.removeItem(at: url) }
        let recorder = TimelapseRecorder(), image = try buffer()
        let end = try await withCheckedThrowingContinuation { continuation in
            recorder.start(url: url, speed: 15, settings: [AVVideoCodecKey: AVVideoCodecType.h264], continuation)
            for index in 0..<300 { recorder.append(image, at: CMTime(value: Int64(index), timescale: 30)) }
            recorder.end(notice: "La grabación se interrumpió.")
            recorder.end(notice: nil)
        }
        #expect(end.notice == "La grabación se interrumpió." && !recorder.isRecording)
        let report = try await ClipValidator.validate(url: url, nominalFPS: 30)
        #expect(report.frameCount == 20 && report.droppedFrames == 0)
    }

    @Test func stoppingBeforeTheFirstFrameIsAnError() async {
        let recorder = TimelapseRecorder()
        await #expect(throws: CaptureError.self) {
            _ = try await withCheckedThrowingContinuation { continuation in
                recorder.start(url: URL(filePath: "/tmp/no.mov"), speed: 15, settings: [:], continuation)
                recorder.end(notice: nil)
            }
        }
    }
}

struct VideoKindTests {
    private func formats() throws -> [FormatDescriptor] {
        final class Token {}
        let url = try #require(Bundle(for: Token.self).url(forResource: "iphone17-formats", withExtension: "json"))
        return try JSONDecoder().decode([FormatDescriptor].self, from: Data(contentsOf: url))
    }

    private func configuration(_ kind: VideoKind, isFront: Bool = false) -> CameraConfiguration {
        var result = CameraConfiguration(resolution: .uhd4K, fps: 60, hdr: true, isFront: isFront)
        result.kind = kind
        return result
    }

    @Test(arguments: [(false, 240.0), (true, 120)]) func slowMotionUsesTheFastestFormat(isFront: Bool, fps: Double) throws {
        let effective = configuration(.slow, isFront: isFront).effective
        #expect(effective.fps == Int(fps) && effective.codec == .hevc && !effective.hdr)
        let format = try #require(FormatSelector.best(for: effective, in: formats()))
        #expect(format.width == 1920 && format.maxFPS == fps && format.isFront == isFront)
    }

    @Test func spatialUsesTheDualCamera() throws {
        let effective = configuration(.spatial, isFront: true).effective
        let format = try #require(FormatSelector.best(for: effective, in: formats()))
        #expect(format.supportsSpatial == true && format.deviceType.hasSuffix("DualWideCamera") && effective.fps == 30)
        #expect(ZoomPlan.range(for: configuration(.spatial)) == 1...1)
    }

    @Test func returningToNormalRestoresTheFormat() {
        var changed = configuration(.slow)
        changed.kind = .normal
        #expect(changed.effective == CameraConfiguration(resolution: .uhd4K, fps: 60, hdr: true))
    }

    @Test func dualIsStillAvailableFromSlowMotion() throws {
        #expect(FormatSelector.dualPair(for: configuration(.slow), in: try formats()) != nil)
    }

    /// Sin la marca de velocidad normal, Fotos reproduce lento el video.
    @Test func slowMotionIsNotMarkedAsNormalSpeed() {
        #expect(RecordingMetadata.items(fps: 240, isSlow: true).isEmpty)
        #expect(!RecordingMetadata.items(fps: 120).isEmpty)
    }

    /// Una barra personalizada antes de existir estos controles debe mostrar los que están encendidos.
    @MainActor @Test func activeSettingsAreAlwaysVisible() {
        let old = "format,flash,action,dualCapture"
        #expect(CameraControl.visible(in: old, for: configuration(.slow), from: [.flash, .kind, .format]) == [.format, .flash, .kind])
        #expect(CameraControl.visible(in: old, for: configuration(.normal), from: [.flash, .kind, .format]) == [.format, .flash])
        var photo = CameraConfiguration(mode: .photo)
        (photo.live, photo.timer) = (true, 3)
        #expect(CameraControl.visible(in: "live,flash", for: photo, from: [.flash, .live, .timer]) == [.live, .flash, .timer])
        #expect(CameraControl.visible(in: old, for: CameraConfiguration(mode: .cine), from: [.flash, .aperture]) == [.flash, .aperture])
    }

    #if targetEnvironment(simulator)
    @MainActor @Test func dualAndKindReplaceEachOther() async throws {
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        let model = CameraModel(state: .ready, defaults: defaults)
        func settle(_ done: () -> Bool) async throws {
            for _ in 0..<200 where !done() { try await Task.sleep(for: .milliseconds(5)) }
            #expect(done())
            try await Task.sleep(for: .milliseconds(20))
        }
        model.toggleDual()
        try await settle { model.configuration.isDual }
        model.setKind(.slow)
        try await settle { model.configuration.kind == .slow }
        #expect(!model.configuration.dual)
        model.toggleDual()
        try await settle { model.configuration.isDual }
        #expect(model.configuration.kind == .normal)
    }

    @MainActor @Test func spatialNeedsTheIPhoneInLandscape() async throws {
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        let model = CameraModel(state: .ready, defaults: defaults)
        model.setKind(.spatial)
        for _ in 0..<200 where model.configuration.kind != .spatial { try await Task.sleep(for: .milliseconds(5)) }
        try await Task.sleep(for: .milliseconds(20))
        model.pressShutter()
        #expect(model.state == .ready && model.notice == "Gira el iPhone en horizontal.")
    }
    #endif
}
