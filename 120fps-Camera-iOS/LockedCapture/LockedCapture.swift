import ExtensionKit
import LockedCameraCapture
import SwiftUI

/// Extensión que iOS abre con el iPhone bloqueado. Muestra la misma cámara que la app.
@main
struct LockedCapture: LockedCameraCaptureExtension {
    var body: some LockedCameraCaptureExtensionScene {
        LockedCameraCaptureUIScene { session in LockedCameraView(session: session) }
    }
}

private struct LockedCameraView: View {
    let session: LockedCameraCaptureSession
    @State private var model: CameraModel?

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let model {
                // La extensión solo existe mientras se ve, por lo que siempre está activa.
                CameraView(model: model, openApp: openApp).environment(\.scenePhase, .active)
            }
        }
        .onAppear { if model == nil { model = CameraModel(store: .locked(session.sessionContentURL)) } }
    }

    private func openApp() {
        // Al abrirse, la app recoge los clips de esta sesión: no debe ocurrir mientras uno se graba o se guarda.
        guard let model, !model.isRecording, model.state != .finishing, !model.isSaving, !model.isTakingPhoto else { return }
        Task {
            do {
                try await session.openApplication(for: NSUserActivity(activityType: NSUserActivityTypeLockedCameraCapture))
            } catch {
                model.notice = "Desbloquea el iPhone para abrir la app."
            }
        }
    }
}
