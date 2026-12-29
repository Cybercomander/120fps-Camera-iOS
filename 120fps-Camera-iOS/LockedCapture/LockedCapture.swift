import ExtensionKit
import LockedCameraCapture
import SwiftUI

/// Extensión que iOS abre con el iPhone bloqueado. Muestra la misma cámara que la app.
@main
struct LockedCapture: LockedCameraCaptureExtension {
    var body: some LockedCameraCaptureExtensionScene {
        LockedCameraCaptureUIScene { _ in
            // La extensión solo existe mientras se ve, por lo que siempre está activa.
            CameraView().environment(\.scenePhase, .active)
        }
    }
}
