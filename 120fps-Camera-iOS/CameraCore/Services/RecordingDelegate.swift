import AVFoundation

/// Resultado de una grabación. `notice` explica por qué la detuvo el sistema.
nonisolated struct RecordingEnd: Sendable {
    let url: URL
    let notice: String?
}

nonisolated extension RecordingEnd {
    /// Un error con la marca de grabación exitosa deja un archivo válido, por lo que se entrega con su motivo.
    init(url: URL, error: Error?) throws {
        guard let error = error as NSError? else {
            self.init(url: url, notice: nil)
            return
        }
        guard error.userInfo[AVErrorRecordingSuccessfullyFinishedKey] as? Bool == true else { throw error }
        let notice = switch AVError.Code(rawValue: error.code) {
        case .diskFull, .maximumFileSizeReached: "Poco espacio: la grabación se detuvo."
        case .sessionWasInterrupted: "La grabación se interrumpió."
        default: "La grabación se detuvo."
        }
        self.init(url: url, notice: notice)
    }
}

/// Operaciones de grabación que usa la interfaz; permite simular al sistema en las pruebas.
nonisolated protocol ClipRecorder: Sendable {
    func record(to url: URL, fps: Int) async throws -> RecordingEnd
    func finishRecording() async
    func recordedSeconds() async -> Double
    /// En ráfaga manda la velocidad: 12 MP, sin flash, Live ni retrato.
    func takePhoto(burst: Bool) async throws -> PhotoCapture
}

nonisolated extension ClipRecorder {
    func takePhoto() async throws -> PhotoCapture { try await takePhoto(burst: false) }
}

/// Adaptador del delegado de grabación a una continuación `async`.
nonisolated final class RecordingDelegate: NSObject, AVCaptureFileOutputRecordingDelegate, @unchecked Sendable {
    private let continuation: CheckedContinuation<RecordingEnd, Error>

    init(_ continuation: CheckedContinuation<RecordingEnd, Error>) { self.continuation = continuation }

    func fileOutput(_ output: AVCaptureFileOutput, didFinishRecordingTo url: URL,
                    from connections: [AVCaptureConnection], error: Error?) {
        continuation.resume(with: Result { try RecordingEnd(url: url, error: error) })
    }
}
