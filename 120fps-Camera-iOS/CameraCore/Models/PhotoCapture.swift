import Foundation

/// Foto recién tomada con lo que la acompaña.
nonisolated struct PhotoCapture: Sendable {
    var data: Data
    /// Versión provisional de una foto grande: Fotos termina de procesarla.
    var isProxy = false
    /// Video corto de una Live Photo.
    var livePhoto: URL?
    /// Explica qué ajuste no se pudo aplicar.
    var notice: String?
}
