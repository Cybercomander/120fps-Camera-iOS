import AVFoundation

/// Adaptador del delegado de grabación a una continuación `async`.
nonisolated final class RecordingDelegate: NSObject, AVCaptureFileOutputRecordingDelegate, @unchecked Sendable {
    private let continuation: CheckedContinuation<URL, Error>

    init(_ continuation: CheckedContinuation<URL, Error>) { self.continuation = continuation }

    /// Un error con la marca de grabación exitosa deja un archivo válido, por lo que se entrega.
    func fileOutput(_ output: AVCaptureFileOutput, didFinishRecordingTo url: URL,
                    from connections: [AVCaptureConnection], error: Error?) {
        if let error, (error as NSError).userInfo[AVErrorRecordingSuccessfullyFinishedKey] as? Bool != true {
            continuation.resume(throwing: error)
        } else {
            continuation.resume(returning: url)
        }
    }
}
