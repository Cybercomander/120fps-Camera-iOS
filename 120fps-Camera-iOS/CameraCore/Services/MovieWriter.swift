import AVFoundation

/// Escribe fotogramas ya compuestos y audio en un archivo. Se usa solo desde la cola de captura.
nonisolated final class MovieWriter {
    private let writer: AVAssetWriter
    private let video: AVAssetWriterInput
    private let audio: AVAssetWriterInput?
    private let adaptor: AVAssetWriterInputPixelBufferAdaptor
    private let frame: CMTime
    /// Momento en que se pidió grabar. La estabilización entrega cada fotograma cerca de medio segundo después,
    /// por lo que inicio, pausa y fin se deciden por la marca de tiempo y no por el momento de llegada.
    private let begin: CMTime
    private var pauses: [(from: CMTime, to: CMTime?)] = []
    private var stop: CMTime?
    private var start: CMTime?
    private var lastFrame = CMTime.invalid
    private var lastAudioEnd = CMTime.invalid
    /// Colas para no perder muestras mientras el archivo está ocupado o el audio espera al primer fotograma.
    private var frames: [(buffer: CVPixelBuffer, time: CMTime)] = []
    private var sounds: [CMSampleBuffer] = []
    private static let maximumQueuedFrames = 30
    private(set) var skippedFrames = 0

    var url: URL { writer.outputURL }
    var error: Error? { writer.status == .failed ? writer.error ?? CaptureError("La grabación se detuvo.") : nil }
    var pool: CVPixelBufferPool? { adaptor.pixelBufferPool }
    var seconds: Double {
        guard let start, lastFrame.isValid else { return 0 }
        return (lastFrame - start + frame).seconds
    }

    init(url: URL, size: CGSize, fps: Int, videoSettings: [String: Any], audioSettings: [String: Any]?,
         begin: CMTime = .zero, transform: CGAffineTransform = .identity, metadata: [AVMetadataItem] = []) throws {
        writer = try AVAssetWriter(url: url, fileType: .mov)
        writer.metadata = metadata
        self.begin = begin
        frame = CMTime(value: 1, timescale: CMTimeScale(fps))
        var settings = videoSettings
        settings[AVVideoWidthKey] = Int(size.width)
        settings[AVVideoHeightKey] = Int(size.height)
        guard writer.canApply(outputSettings: settings, forMediaType: .video) else { throw CaptureError("No se puede grabar video.") }
        video = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        video.expectsMediaDataInRealTime = true
        video.transform = transform
        adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: video, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
            kCVPixelBufferWidthKey as String: Int(size.width),
            kCVPixelBufferHeightKey as String: Int(size.height),
            kCVPixelBufferMetalCompatibilityKey as String: true,
            kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any],
        ])
        writer.add(video)
        if let audioSettings, writer.canApply(outputSettings: audioSettings, forMediaType: .audio) {
            let input = AVAssetWriterInput(mediaType: .audio, outputSettings: audioSettings)
            input.expectsMediaDataInRealTime = true
            writer.add(input)
            audio = input
        } else {
            audio = nil
        }
        // Fragmentos cortos: si la app se cierra, solo se pierden los últimos segundos.
        writer.movieFragmentInterval = CMTime(value: 2, timescale: 1)
        guard writer.startWriting() else { throw writer.error ?? CaptureError("No se puede grabar video.") }
    }

    /// Posición en el archivo de una marca de la cámara; `nil` si cae fuera de lo que se pidió grabar.
    /// Cada pausa se redondea a fotogramas completos para que el corte no deje hueco.
    private func position(of time: CMTime) -> CMTime? {
        if time < begin { return nil }
        if let stop, time >= stop { return nil }
        var removed = CMTime.zero
        for pause in pauses where time >= pause.from {
            guard let to = pause.to, time >= to else { return nil }
            removed = removed + (to - pause.from)
        }
        return time - removed
    }

    func append(_ buffer: CVPixelBuffer, at time: CMTime) {
        guard writer.status == .writing, let position = position(of: time) else { return }
        if start == nil {
            start = position
            writer.startSession(atSourceTime: position)
        }
        if frames.count < Self.maximumQueuedFrames { frames.append((buffer, position)) } else { skippedFrames += 1 }
        drain()
    }

    func append(audio sample: CMSampleBuffer) {
        guard audio != nil, writer.status == .writing, position(of: CMSampleBufferGetPresentationTimeStamp(sample)) != nil else { return }
        sounds.append(sample)
        drain()
    }

    /// Escribe lo pendiente mientras el archivo lo acepte.
    private func drain() {
        while let next = frames.first, video.isReadyForMoreMediaData {
            frames.removeFirst()
            if adaptor.append(next.buffer, withPresentationTime: next.time) { lastFrame = next.time } else { skippedFrames += 1 }
        }
        guard let start, let audio else { return }
        while let sample = sounds.first, audio.isReadyForMoreMediaData {
            sounds.removeFirst()
            write(sample, to: audio, from: start)
        }
    }

    private func write(_ sample: CMSampleBuffer, to audio: AVAssetWriterInput, from start: CMTime) {
        guard let time = position(of: CMSampleBufferGetPresentationTimeStamp(sample)), time >= start,
              !lastAudioEnd.isValid || time >= lastAudioEnd - CMTime(value: 1, timescale: 1000) else { return }
        var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 48_000), presentationTimeStamp: time, decodeTimeStamp: .invalid)
        CMSampleBufferGetSampleTimingInfo(sample, at: 0, timingInfoOut: &timing)
        timing.presentationTimeStamp = time
        var moved: CMSampleBuffer?
        CMSampleBufferCreateCopyWithNewTiming(allocator: nil, sampleBuffer: sample, sampleTimingEntryCount: 1,
                                              sampleTimingArray: &timing, sampleBufferOut: &moved)
        if let moved, audio.append(moved) { lastAudioEnd = time + CMSampleBufferGetDuration(sample) }
    }

    func pause(at time: CMTime) {
        if pauses.isEmpty || pauses.last?.to != nil { pauses.append((time, nil)) }
    }

    func resume(at time: CMTime) {
        guard let pause = pauses.last, pause.to == nil else { return }
        let count = max(1, ((time - pause.from).seconds / frame.seconds).rounded())
        pauses[pauses.count - 1].to = pause.from + CMTimeMultiply(frame, multiplier: Int32(count))
    }

    /// Lo posterior a `time` se descarta. El archivo está completo cuando llega un fotograma con `isComplete`.
    func stop(at time: CMTime) { if stop == nil { stop = time } }
    func isComplete(at time: CMTime) -> Bool { stop.map { time >= $0 } ?? false }

    /// Cierra el archivo. Sin fotogramas no hay video que guardar.
    func finish() async throws {
        // Espera breve para escribir lo que quedó en cola.
        for _ in 0..<200 where !(frames.isEmpty && sounds.isEmpty) && writer.status == .writing && start != nil {
            drain()
            try? await Task.sleep(for: .milliseconds(5))
        }
        if let error { throw error }
        guard start != nil else {
            writer.cancelWriting()
            throw CaptureError("La grabación no alcanzó a empezar.")
        }
        video.markAsFinished()
        audio?.markAsFinished()
        await writer.finishWriting()
        if let error { throw error }
    }
}
