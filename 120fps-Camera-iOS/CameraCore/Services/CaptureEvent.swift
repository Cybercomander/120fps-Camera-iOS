import AVFoundation

/// Respuesta a la presión térmica: nunca se bajan los fps, se avisa o se detiene.
nonisolated enum ThermalPolicy: Equatable, Sendable {
    case normal, warn, stop

    init(_ level: AVCaptureDevice.SystemPressureState.Level) {
        self = switch level {
        case .serious: .warn
        case .critical, .shutdown: .stop
        default: .normal
        }
    }
}

/// Avisos del motor de captura a la interfaz. Patrón Observador.
nonisolated enum CaptureEvent: Equatable, Sendable {
    case pressure(ThermalPolicy)
    case sessionFailed
    case sessionStopped
    case subjectChanged
    /// Valores que el usuario cambió desde el botón Control de Cámara.
    case zoomed(Double)
    case exposed(Float)
    case frameRate(Int)
    case subjects([Subject])
    /// Texto de un código QR a la vista.
    case code(String)
    case lensIsDirty
    /// Consejo para mejorar la toma.
    case hint(String)
    /// Encuadre que recomienda la cámara frontal en AUTO.
    case framed(isLandscape: Bool, zoom: Double)
}
