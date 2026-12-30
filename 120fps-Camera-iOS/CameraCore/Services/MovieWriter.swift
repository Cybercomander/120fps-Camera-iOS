import AVFoundation

/// Escribe fotogramas ya compuestos y audio en un archivo. Se usa solo desde la cola de captura.
nonisolated final class MovieWriter {
    private let writer: AVAssetWriter
    private let video: AVAssetWriterInput.PixelBufferReceiver
    private let audio: AVAssetWriterInput.SampleBufferReceiver?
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
    private var frames: [(buffer: CVReadOnlyPixelBuffer, time: CMTime)] = []
    private var sounds: [CMSampleBuffer] = []
    private static let maximumQueuedFrames = 30
    private(set) var skippedFrames = 0

    var url: URL { writer.outputURL }
    var error: Error? { writer.status == .failed ? writer.error ?? CaptureError("La grabación se detuvo.") : nil }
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
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        input.transform = transform
        input.keepUpWithCamera()
        video = writer.inputPixelBufferReceiver(for: input, pixelBufferAttributes: CVPixelBufferCreationAttributes(
            pixelFormatType: CVPixelFormatType(rawValue: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange),
            size: CVImageSize(size), compatibility: .metalTexture))
        if let audioSettings, writer.canApply(outputSettings: audioSettings, forMediaType: .audio) {
            let input = AVAssetWriterInput(mediaType: .audio, outputSettings: audioSettings)
            input.keepUpWithCamera()
            audio = writer.inputReceiver(for: input)
        } else {
            audio = nil
        }
        // Fragmentos cortos: si la app se cierra, solo se pierden los últimos segundos.
        writer.movieFragmentInterval = CMTime(value: 2, timescale: 1)
        try writer.start()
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
        nonisolated(unsafe) let buffer = buffer
        append(CVReadOnlyPixelBuffer(unsafeBuffer: buffer), at: time)
    }

    /// Dibuja el fotograma en un búfer del propio archivo y lo escribe.
    func append(at time: CMTime, render: (CVPixelBuffer) -> Void) {
        guard let buffer = try? video.pixelBufferPool?.makeMutablePixelBuffer() else { return }
        buffer.withUnsafeBuffer { render($0) }
        append(CVReadOnlyPixelBuffer(buffer), at: time)
    }

    private func append(_ buffer: CVReadOnlyPixelBuffer, at time: CMTime) {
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
        do {
            while let next = frames.first, try video.appendImmediately(next.buffer, with: next.time) {
                frames.removeFirst()
                lastFrame = next.time
            }
            guard let start, let audio else { return }
            while let sample = sounds.first, try write(sample, to: audio, from: start) { sounds.removeFirst() }
        } catch {
            // El archivo falló: `error` lo informa y quien graba termina.
        }
    }

    /// `false` si el archivo está ocupado y hay que reintentar. Una muestra fuera de lo grabado se descarta.
    private func write(_ sample: CMSampleBuffer, to audio: AVAssetWriterInput.SampleBufferReceiver, from start: CMTime) throws -> Bool {
        guard let time = position(of: CMSampleBufferGetPresentationTimeStamp(sample)), time >= start,
              !lastAudioEnd.isValid || time >= lastAudioEnd - CMTime(value: 1, timescale: 1000) else { return true }
        var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 48_000), presentationTimeStamp: time, decodeTimeStamp: .invalid)
        CMSampleBufferGetSampleTimingInfo(sample, at: 0, timingInfoOut: &timing)
        timing.presentationTimeStamp = time
        var moved: CMSampleBuffer?
        CMSampleBufferCreateCopyWithNewTiming(allocator: nil, sampleBuffer: sample, sampleTimingEntryCount: 1,
                                              sampleTimingArray: &timing, sampleBufferOut: &moved)
        guard let moved else { return true }
        nonisolated(unsafe) let ready = moved
        guard try audio.appendImmediately(CMReadySampleBuffer(unsafeBuffer: ready)) else { return false }
        lastAudioEnd = time + CMSampleBufferGetDuration(sample)
        return true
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
        video.finish()
        audio?.finish()
        await writer.finishWriting()
        if let error { throw error }
    }
}

nonisolated private extension AVAssetWriterInput {
    /// Swift da `expectsMediaDataInRealTime` por reemplazada con `appendImmediately`, pero sin ella un codificador lento
    /// rechaza casi todos los fotogramas (medido en iOS 27.3: 5 de 200 escritos; con ella, 200). Por eso se activa por su clave.
    func keepUpWithCamera() { setValue(true, forKey: "expectsMediaDataInRealTime") }
}
