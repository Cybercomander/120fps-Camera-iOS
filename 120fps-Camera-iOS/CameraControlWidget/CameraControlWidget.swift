import SwiftUI
import WidgetKit

/// Control del sistema que abre la cámara desde la pantalla bloqueada, el Centro de control y los botones físicos.
@main
struct CameraControlBundle: WidgetBundle {
    var body: some Widget { OpenCameraControl() }
}

struct OpenCameraControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "Cybercomander.120fps.camera") {
            ControlWidgetButton(action: OpenCameraIntent()) { Label("120 FPS", systemImage: "video.fill") }
        }
        .displayName("120 FPS")
        .description("Abre la cámara.")
    }
}
