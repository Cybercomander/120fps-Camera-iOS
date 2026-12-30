import AVFoundation

/// Adaptador del delegado de foto a una continuación `async`. Entrega el resultado una sola vez.
nonisolated final class PhotoDelegate: NSObject, AVCapturePhotoCaptureDelegate, @unchecked Sendable {
    private let continuation: CheckedContinuation<PhotoCapture, Error>
    private var photo: PhotoCapture?
    private var livePhoto: URL?

    init(_ continuation: CheckedContinuation<PhotoCapture, Error>) { self.continuation = continuation }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        if error == nil { self.photo = photo.fileDataRepresentation().map { PhotoCapture(data: $0) } }
    }

    /// Las fotos de 24 MP llegan como versión provisional que Fotos termina.
    func photoOutput(_ output: AVCapturePhotoOutput, didFinishCapturingDeferredPhotoProxy proxy: AVCaptureDeferredPhotoProxy?, error: Error?) {
        if error == nil { photo = proxy?.fileDataRepresentation().map { PhotoCapture(data: $0, isProxy: true) } }
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingLivePhotoToMovieFileAt url: URL, duration: CMTime,
                     photoDisplayTime: CMTime, resolvedSettings: AVCaptureResolvedPhotoSettings, error: Error?) {
        if error == nil { livePhoto = url }
    }

    /// Última llamada garantizada de cada captura, incluso si falló.
    func photoOutput(_ output: AVCapturePhotoOutput, didFinishCaptureFor settings: AVCaptureResolvedPhotoSettings, error: Error?) {
        if var photo {
            photo.livePhoto = livePhoto
            continuation.resume(returning: photo)
        } else {
            continuation.resume(throwing: error ?? CaptureError("No se pudo tomar la foto."))
        }
    }
}
