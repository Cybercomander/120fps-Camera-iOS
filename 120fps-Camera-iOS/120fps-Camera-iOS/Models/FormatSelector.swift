/// Elige el formato de cámara para unos ajustes. Funciones puras sobre `FormatDescriptor`.
nonisolated enum FormatSelector {
    /// Estabilización usada por el modo Acción (`cinematicExtendedEnhanced`).
    private static let actionStabilization = 5

    /// Filtra los formatos válidos y prefiere el de menor máximo de fps y sin binning.
    static func best(for configuration: CameraConfiguration, in formats: [FormatDescriptor]) -> FormatDescriptor? {
        let pixelFormats = configuration.hdr ? ["x420"] : ["420v", "420f"]
        let fps = Double(configuration.fps)
        let lens = "AVCaptureDeviceTypeBuiltIn" + (configuration.ultraWide && !configuration.isFront ? "UltraWideCamera" : "WideAngleCamera")
        return formats
            .filter {
                $0.deviceType == lens && $0.isFront == configuration.isFront
                    && $0.width == configuration.resolution.width && $0.height == configuration.resolution.height
                    && $0.minFPS <= fps && fps <= $0.maxFPS
                    && pixelFormats.contains($0.pixelFormat) && (!configuration.hdr || $0.supportsHLG)
                    && (!configuration.action || $0.stabilizationModes.contains(actionStabilization))
            }
            .min { rank($0) < rank($1) }
    }

    /// Ajusta la combinación a lo que el dispositivo admite y explica cualquier cambio de fps.
    static func resolve(_ requested: CameraConfiguration,
                        in formats: [FormatDescriptor]) -> (configuration: CameraConfiguration, notice: String?) {
        var configuration = requested
        if configuration.hdr { configuration.codec = .hevc }
        if best(for: configuration, in: formats) != nil { return (configuration, nil) }

        for fps in CameraConfiguration.frameRates.reversed() where fps < requested.fps {
            configuration.fps = fps
            if best(for: configuration, in: formats) != nil {
                let feature = requested.hdr ? "HDR" : requested.action ? "Acción" : requested.resolution.title
                return (configuration, "\(feature) no admite \(requested.fps) fps en este iPhone; se usan \(fps) fps.")
            }
        }
        return (requested, "Este ajuste no está disponible en este iPhone.")
    }

    private static func rank(_ format: FormatDescriptor) -> (Double, Int, Int) {
        (format.maxFPS, format.isBinned ? 1 : 0, format.pixelFormat == "420f" ? 1 : 0)
    }
}
