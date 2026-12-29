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
    case subjectChanged
}
