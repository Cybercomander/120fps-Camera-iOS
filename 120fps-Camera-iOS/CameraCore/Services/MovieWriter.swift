import AVFoundation

/// Escribe fotogramas ya compuestos y audio en un archivo. Se usa solo desde la cola de captura.
nonisolated final class MovieWriter {
    private let writer: AVAssetWriter
    private let video: AVAssetWriterInput
    private let audio: AVAssetWriterInput?
    private let adaptor: AVAssetWriterInputPixelBufferAdaptor
    private let frame: CMTime
    private var start: CMTime?
    private var lastFrame = CMTime.invalid
    private var lastAudioEnd = CMTime.invalid
    /// Tiempo pausado acumulado; se resta a cada marca para no dejar huecos.
    private var offset = CMTime.zero
    private var isPaused = false
    private var isResuming = false
    private(set) var skippedFrames = 0

    var url: URL { writer.outputURL }
    var error: Error? { writer.status == .failed ? writer.error ?? CaptureError("La grabación se detuvo.") : nil }
    var pool: CVPixelBufferPool? { adaptor.pixelBufferPool }
    var seconds: Double {
        guard let start, lastFrame.isValid else { return 0 }
        return (lastFrame - start + frame).seconds
    }

    init(url: URL, size: CGSize, fps: Int, videoSettings: [String: Any], audioSettings: [String: Any]?,
         transform: CGAffineTransform = .identity) throws {
        writer = try AVAssetWriter(url: url, fileType: .mov)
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

    func append(_ buffer: CVPixelBuffer, at time: CMTime) {
        guard !isPaused, writer.status == .writing else { return }
        if start == nil {
            start = time
            writer.startSession(atSourceTime: time)
        }
        if isResuming {
            // El primer fotograma tras la pausa queda justo después del último escrito.
            if lastFrame.isValid { offset = time - (lastFrame + frame) }
            isResuming = false
        }
        guard video.isReadyForMoreMediaData, adaptor.append(buffer, withPresentationTime: time - offset) else {
            skippedFrames += 1
            return
        }
        lastFrame = time - offset
    }

    func append(audio sample: CMSampleBuffer) {
        guard let audio, let start, !isPaused, !isResuming, writer.status == .writing, audio.isReadyForMoreMediaData else { return }
        let time = CMSampleBufferGetPresentationTimeStamp(sample) - offset
        guard time >= start, !lastAudioEnd.isValid || time >= lastAudioEnd - CMTime(value: 1, timescale: 1000) else { return }
        var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 48_000), presentationTimeStamp: time, decodeTimeStamp: .invalid)
        CMSampleBufferGetSampleTimingInfo(sample, at: 0, timingInfoOut: &timing)
        timing.presentationTimeStamp = time
        var moved: CMSampleBuffer?
        CMSampleBufferCreateCopyWithNewTiming(allocator: nil, sampleBuffer: sample, sampleTimingEntryCount: 1,
                                              sampleTimingArray: &timing, sampleBufferOut: &moved)
        if let moved, audio.append(moved) { lastAudioEnd = time + CMSampleBufferGetDuration(sample) }
    }

    func pause() { isPaused = true }

    func resume() {
        guard isPaused else { return }
        isPaused = false
        isResuming = true
    }

    /// Cierra el archivo. Sin fotogramas no hay video que guardar.
    func finish() async throws {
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
