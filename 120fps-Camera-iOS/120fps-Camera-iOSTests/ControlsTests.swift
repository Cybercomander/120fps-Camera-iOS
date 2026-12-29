import AVFoundation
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
            #expect(try await service.takePhoto().count > 10_000)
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
}
#endif
