import AVFoundation

/// Medición de un clip grabado. Patrón: objeto de valor.
nonisolated struct ClipReport: Codable, Equatable, Sendable {
    var effectiveFPS: Double
    var droppedFrames: Int
    var longestGap: Double
    var frameCount = 0
    var codec = ""
    var width = 0
    var height = 0
}

/// Comprueba la frecuencia real de un video a partir de las marcas de tiempo de presentación.
nonisolated enum ClipValidator {
    /// Algoritmo lineal sobre las marcas ordenadas: un intervalo mayor a 1.5 fotogramas nominales cuenta como pérdida.
    static func analyze(timestamps: [Double], nominalFPS: Double) -> ClipReport {
        let sorted = timestamps.sorted()
        guard let first = sorted.first, let last = sorted.last, last > first else {
            return ClipReport(effectiveFPS: 0, droppedFrames: 0, longestGap: 0, frameCount: sorted.count)
        }
        let gaps = zip(sorted.dropFirst(), sorted).map { $0 - $1 }
        let dropped = gaps.reduce(0) { total, gap in
            let frames = gap * nominalFPS
            return frames > 1.5 ? total + Int(frames.rounded()) - 1 : total
        }
        return ClipReport(effectiveFPS: Double(sorted.count - 1) / (last - first),
                          droppedFrames: dropped,
                          longestGap: gaps.max() ?? 0,
                          frameCount: sorted.count)
    }

    /// Lee las muestras comprimidas, sin decodificar, y agrega códec y resolución.
    static func validate(url: URL, nominalFPS: Double) async throws -> ClipReport {
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let descriptions = try await track.load(.formatDescriptions)
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
        reader.add(output)
        guard reader.startReading() else { throw reader.error ?? CocoaError(.fileReadUnknown) }

        var timestamps: [Double] = []
        while let buffer = output.copyNextSampleBuffer() {
            for index in 0..<CMSampleBufferGetNumSamples(buffer) {
                var timing = CMSampleTimingInfo()
                guard CMSampleBufferGetSampleTimingInfo(buffer, at: index, timingInfoOut: &timing) == noErr else { continue }
                timestamps.append(timing.presentationTimeStamp.seconds)
            }
        }
        if reader.status == .failed { throw reader.error ?? CocoaError(.fileReadUnknown) }

        var report = analyze(timestamps: timestamps, nominalFPS: nominalFPS)
        if let description = descriptions.first {
            report.codec = fourCharString(CMFormatDescriptionGetMediaSubType(description))
            let size = CMVideoFormatDescriptionGetDimensions(description)
            (report.width, report.height) = (Int(size.width), Int(size.height))
        }
        return report
    }
}

/// Convierte un código FourCC de CoreMedia en texto legible.
nonisolated func fourCharString(_ code: FourCharCode) -> String {
    String(bytes: [24, 16, 8, 0].map { UInt8(truncatingIfNeeded: code >> $0) }, encoding: .ascii) ?? "\(code)"
}
