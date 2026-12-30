import AVFoundation

/// Graba un time-lapse: de los fotogramas de la cámara conserva los que indica `TimelapseClock` y los escribe a 30 fps, sin audio.
/// Se usa solo desde la cola de captura.
nonisolated final class TimelapseRecorder: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    let output = AVCaptureVideoDataOutput()
    private var url: URL?
    private var settings: [String: Any] = [:]
    private var metadata: [AVMetadataItem] = []
    private var begin = CMTime.zero
    private var clock = TimelapseClock(speed: 15)
    private var writer: MovieWriter?
    private var ending: CheckedContinuation<RecordingEnd, Error>?

    var isRecording: Bool { ending != nil }
    var seconds: Double { clock.seconds }

    /// Ignora los fotogramas anteriores a `begin`. Desde esta llamada, `end` ya puede detener la grabación.
    func start(url: URL, speed: Int, settings: [String: Any], metadata: [AVMetadataItem] = [], from begin: CMTime = .zero,
               _ continuation: CheckedContinuation<RecordingEnd, Error>) {
        (self.url, self.settings, self.metadata, self.begin, clock, ending) = (url, settings, metadata, begin, TimelapseClock(speed: speed), continuation)
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sample: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let image = CMSampleBufferGetImageBuffer(sample) else { return }
        append(image, at: CMSampleBufferGetPresentationTimeStamp(sample))
    }

    func append(_ image: CVPixelBuffer, at time: CMTime) {
        guard isRecording, time >= begin, let url, let position = clock.position(of: time) else { return }
        do {
            // El tamaño se toma del primer fotograma, que ya viene girado.
            let size = CGSize(width: CVPixelBufferGetWidth(image), height: CVPixelBufferGetHeight(image))
            let writer = try self.writer ?? MovieWriter(url: url, size: size, fps: 30, videoSettings: settings, audioSettings: nil, metadata: metadata)
            self.writer = writer
            writer.append(image, at: position)
            if writer.error != nil { return end(notice: nil) }
            if !url.hasSpaceToRecord { end(notice: "Poco espacio: la grabación se detuvo.") }
        } catch {
            finish(.failure(error))
        }
    }

    func pause(at time: CMTime) { clock.pause(at: time) }
    func resume(at time: CMTime) { clock.resume(at: time) }

    /// Cierra el archivo una sola vez, sea por el usuario o por el sistema.
    func end(notice: String?) {
        guard let ending else { return }
        guard let writer else { return finish(.failure(CaptureError("La grabación no alcanzó a empezar."))) }
        (self.writer, self.ending) = (nil, nil)
        nonisolated(unsafe) let closing = writer
        Task {
            do {
                try await closing.finish()
                ending.resume(returning: RecordingEnd(url: closing.url, notice: notice))
            } catch {
                ending.resume(throwing: error)
            }
        }
    }

    private func finish(_ result: Result<RecordingEnd, Error>) {
        ending?.resume(with: result)
        (writer, ending) = (nil, nil)
    }
}

nonisolated extension URL {
    /// Espacio mínimo para grabar: 500 MB libres en el volumen del archivo.
    var hasSpaceToRecord: Bool {
        // Una URL nueva evita el valor que conserva la anterior.
        let folder = URL(fileURLWithPath: deletingLastPathComponent().path)
        guard let free = try? folder.resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity else { return true }
        return free >= 500_000_000
    }
}
