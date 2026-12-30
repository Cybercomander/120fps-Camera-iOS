import AVFoundation

/// Opciones de la salida de foto en el modo FOTO. Cada una se consulta antes de asignarla: AVFoundation cierra la app si no la admite.
nonisolated extension AVCapturePhotoOutput {
    /// Requiere el formato de fotos ya activo.
    func prepare(for configuration: CameraConfiguration, format: AVCaptureDevice.Format) {
        if isLivePhotoCaptureSupported { isLivePhotoCaptureEnabled = configuration.live }
        if isDepthDataDeliverySupported { isDepthDataDeliveryEnabled = configuration.portrait }
        if isPortraitEffectsMatteDeliverySupported { isPortraitEffectsMatteDeliveryEnabled = configuration.portrait }
        // iOS solo entrega 24 MP (18 al frente) como foto provisional que termina Fotos.
        if isAutoDeferredPhotoDeliverySupported { isAutoDeferredPhotoDeliveryEnabled = configuration.photoSize == .mp24 }
        if isContentAwareDistortionCorrectionSupported {
            isContentAwareDistortionCorrectionEnabled = configuration.lensCorrection && !configuration.portrait
        }
        if configuration.fastShooting {
            // El orden importa: cada opción requiere la anterior.
            if isZeroShutterLagSupported { isZeroShutterLagEnabled = true }
            if isResponsiveCaptureSupported { isResponsiveCaptureEnabled = true }
            if isFastCapturePrioritizationSupported { isFastCapturePrioritizationEnabled = true }
        }
        if let size = format.supportedMaxPhotoDimensions.filter({ $0.pixels <= configuration.photoSize.maxPixels }).max(by: { $0.pixels < $1.pixels }) {
            maxPhotoDimensions = size
        }
    }

    /// Ajustes de una sola toma.
    func settings(for configuration: CameraConfiguration, flash: AVCaptureDevice.FlashMode) -> AVCapturePhotoSettings {
        let codec: AVVideoCodecType = configuration.jpeg ? .jpeg : .hevc
        let settings = availablePhotoCodecTypes.contains(codec)
            ? AVCapturePhotoSettings(format: [AVVideoCodecKey: codec]) : AVCapturePhotoSettings()
        settings.photoQualityPrioritization = maxPhotoQualityPrioritization
        settings.maxPhotoDimensions = maxPhotoDimensions
        if supportedFlashModes.contains(flash) { settings.flashMode = flash }
        if flash != .off, isAutoRedEyeReductionSupported { settings.isAutoRedEyeReductionEnabled = true }
        if isLivePhotoCaptureEnabled { settings.livePhotoMovieFileURL = .temporaryDirectory.appending(path: "\(UUID().uuidString).mov") }
        settings.isDepthDataDeliveryEnabled = isDepthDataDeliveryEnabled
        settings.isPortraitEffectsMatteDeliveryEnabled = isPortraitEffectsMatteDeliveryEnabled
        settings.isAutoContentAwareDistortionCorrectionEnabled = isContentAwareDistortionCorrectionEnabled
        return settings
    }
}

nonisolated extension AVCapturePhotoSettings {
    /// Toma de una ráfaga: el menor tamaño y sin nada que retrase la siguiente.
    func makeFast(_ format: AVCaptureDevice.Format) {
        photoQualityPrioritization = .speed
        flashMode = .off
        isAutoRedEyeReductionEnabled = false
        livePhotoMovieFileURL = nil
        isPortraitEffectsMatteDeliveryEnabled = false
        isDepthDataDeliveryEnabled = false
        isAutoContentAwareDistortionCorrectionEnabled = false
        if let size = format.supportedMaxPhotoDimensions.min(by: { $0.pixels < $1.pixels }) { maxPhotoDimensions = size }
    }
}

private nonisolated extension CMVideoDimensions {
    var pixels: Int { Int(width) * Int(height) }
}

private nonisolated extension PhotoSize {
    /// Tope de cada opción, con margen para el sensor cuadrado frontal (16 MP que se entregan como 12).
    var maxPixels: Int { switch self { case .mp12: 17_000_000 case .mp24: 25_000_000 case .mp48: 50_000_000 } }
}

nonisolated extension AVCaptureDevice {
    /// Las proporciones se nombran desde el sensor, que está girado: 4:3 sale vertical y 3:4, horizontal (medido en el iPhone 17).
    func setLandscapeFrame(_ isLandscape: Bool) {
        let ratio: AVCaptureDevice.AspectRatio = isLandscape ? .ratio3x4 : .ratio4x3
        guard activeFormat.supportedDynamicAspectRatios.contains(ratio) else { return }
        withLock { $0.setDynamicAspectRatio(ratio, completionHandler: nil) }
    }
}
