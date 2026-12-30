/// Elige el formato de cámara para unos ajustes. Funciones puras sobre `FormatDescriptor`.
nonisolated enum FormatSelector {
    /// Estabilización usada por el modo Acción (`cinematicExtendedEnhanced`).
    private static let actionStabilization = 5

    /// Filtra los formatos válidos y prefiere el de menor máximo de fps y sin binning.
    static func best(for configuration: CameraConfiguration, in formats: [FormatDescriptor]) -> FormatDescriptor? {
        let pixelFormats = configuration.hdr ? ["x420"] : ["420v", "420f"]
        let fps = Double(configuration.fps)
        let isCine = configuration.mode == .cine
        // Apple solo ofrece CINE en la cámara trasera dual virtual y en la frontal ultra gran angular.
        // El video espacial usa los dos lentes traseros.
        let camera = configuration.isSpatial ? "DualWideCamera"
            : isCine ? (configuration.isFront ? "UltraWideCamera" : "DualWideCamera")
            : configuration.ultraWide && !configuration.isFront ? "UltraWideCamera" : "WideAngleCamera"
        let lens = "AVCaptureDeviceTypeBuiltIn" + camera
        return formats
            .filter {
                $0.deviceType == lens && $0.isFront == configuration.isFront
                    && $0.width == configuration.resolution.width && $0.height == configuration.resolution.height
                    && $0.minFPS <= fps && fps <= $0.maxFPS
                    && pixelFormats.contains($0.pixelFormat) && (!configuration.hdr || $0.supportsHLG)
                    && (!configuration.action || $0.stabilizationModes.contains(actionStabilization))
                    && (!isCine || fps <= $0.cinematicMaxFPS ?? 0)
                    && (!configuration.isSpatial || $0.supportsSpatial == true)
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

    /// Formatos simultáneos de 1080p a 60 fps. La frontal usa binning porque va en el recuadro pequeño: sin él,
    /// el costo térmico medido en el iPhone 17 pasa de 0.9 a 2 y iOS no lo sostiene.
    static func dualPair(for configuration: CameraConfiguration,
                         in formats: [FormatDescriptor]) -> (back: FormatDescriptor, front: FormatDescriptor)? {
        var back = configuration
        (back.mode, back.dual, back.kind) = (.video, true, .normal)
        back = back.effective
        var front = back
        front.isFront = true
        let shared = formats.filter { $0.supportsMultiCam && $0.maxFPS == 60 }
        guard let backFormat = best(for: back, in: shared.filter { !$0.isBinned }),
              let frontFormat = best(for: front, in: shared.filter(\.isBinned)) else { return nil }
        return (backFormat, frontFormat)
    }

    private static func rank(_ format: FormatDescriptor) -> (Double, Int, Int) {
        (format.maxFPS, format.isBinned ? 1 : 0, format.pixelFormat == "420f" ? 1 : 0)
    }
}
