import AVFoundation

/// Adaptador del delegado de foto a una continuación `async`. Entrega el resultado una sola vez.
nonisolated final class PhotoDelegate: NSObject, AVCapturePhotoCaptureDelegate, @unchecked Sendable {
    private let continuation: CheckedContinuation<Data, Error>
    private var data: Data?

    init(_ continuation: CheckedContinuation<Data, Error>) { self.continuation = continuation }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        if error == nil { data = photo.fileDataRepresentation() }
    }

    /// Última llamada garantizada de cada captura, incluso si falló.
    func photoOutput(_ output: AVCapturePhotoOutput, didFinishCaptureFor settings: AVCaptureResolvedPhotoSettings, error: Error?) {
        if let data { continuation.resume(returning: data) } else {
            continuation.resume(throwing: error ?? CaptureError("No se pudo tomar la foto."))
        }
    }
}
