import AppIntents

/// Patrón Comando: orden de abrir la cámara. Debe pertenecer a la app, al control y a la extensión de captura;
/// iOS decide cuál abrir según si el iPhone está bloqueado.
struct OpenCameraIntent: CameraCaptureIntent {
    /// Ajustes que la app comparte con la extensión, que no puede leer `UserDefaults`.
    typealias AppContext = CameraConfiguration

    static let title: LocalizedStringResource = "Abrir 120 FPS"
    static let description = IntentDescription("Abre la cámara para grabar o tomar fotos.")

    @MainActor
    func perform() async throws -> some IntentResult { .result() }
}
