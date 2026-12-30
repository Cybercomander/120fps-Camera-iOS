/// Traduce el zoom mostrado (.5× a 10×) a lente y factor. A 120 fps no hay cámara virtual,
/// por lo que cada lente se usa por separado y no se cambia mientras se graba.
nonisolated struct ZoomPlan: Equatable, Sendable {
    var ultraWide: Bool
    var factor: Double
    var display: Double
}

nonisolated extension ZoomPlan {
    static func display(factor: Double, ultraWide: Bool) -> Double { ultraWide ? factor * 0.5 : factor }

    /// Zoom que se puede elegir en pantalla. CINE y Retrato tienen el rango que admite Apple.
    static func range(for configuration: CameraConfiguration) -> ClosedRange<Double> {
        let isFront = configuration.effective.isFront
        return switch configuration.mode {
        case .cine: 1...(isFront ? 1 : 3)
        case .photo where configuration.portrait: 1...(isFront ? 1 : 3)
        case .photo: isFront ? 1...6 : 0.5...10
        case .video where configuration.isSpatial: 1...1
        case .video: (isFront ? 1 : 0.5)...6
        }
    }

    init(display requested: Double, isRecording: Bool, _ configuration: CameraConfiguration) {
        var range = Self.range(for: configuration)
        guard !configuration.usesDualLens else {
            // La cámara trasera dual virtual empieza en .5×: su factor es el doble del zoom mostrado.
            let display = min(max(requested, range.lowerBound), range.upperBound)
            self.init(ultraWide: false, factor: display / 0.5, display: display)
            return
        }
        if isRecording, !configuration.ultraWide { range = 1...range.upperBound }
        let display = min(max(requested, range.lowerBound), range.upperBound)
        let ultraWide = !configuration.effective.isFront && (isRecording ? configuration.ultraWide : display < 1)
        self.init(ultraWide: ultraWide, factor: ultraWide ? display / 0.5 : display, display: display)
    }
}
