/// Incompatibilidades entre los ajustes de FOTO. Función pura: gana lo último que eligió el usuario.
nonisolated enum PhotoRules {
    /// Ajuste activo que puede chocar con otro.
    private enum Feature {
        case live, portrait, crop, mp24, mp48

        func isActive(in configuration: CameraConfiguration) -> Bool {
            switch self {
            case .live: configuration.live
            case .portrait: configuration.portrait
            case .crop: configuration.aspect != .fourThree
            case .mp24: configuration.photoSize == .mp24
            case .mp48: configuration.photoSize == .mp48
            }
        }

        func name(in configuration: CameraConfiguration) -> String {
            switch self {
            case .live: "Live"
            case .portrait: "Retrato"
            case .crop: configuration.aspect.rawValue
            case .mp24, .mp48: "\(configuration.photoSize.rawValue) MP"
            }
        }

        /// Apaga el ajuste y explica el motivo.
        func turnOff(in configuration: inout CameraConfiguration, because winner: Feature) -> String {
            let (own, other) = (name(in: configuration), winner.name(in: configuration))
            switch self {
            case .live: configuration.live = false
            case .portrait: configuration.portrait = false
            case .crop:
                configuration.aspect = .fourThree
                return "Cambió a 4:3: \(other) no admite \(own)."
            case .mp24, .mp48:
                configuration.photoSize = .mp12
                return "Cambió a 12 MP: \(other) no admite \(own)."
            }
            return "\(own) se apagó: no admite \(other)."
        }
    }

    /// Los 24 MP llegan como foto provisional que termina Fotos, por lo que la app no puede recortarlos.
    private static let conflicts: [(Feature, Feature)] = [
        (.portrait, .live), (.portrait, .mp24), (.portrait, .mp48), (.mp48, .live), (.crop, .live), (.crop, .mp24),
    ]

    static func resolve(_ requested: CameraConfiguration, from previous: CameraConfiguration) -> (configuration: CameraConfiguration, notice: String?) {
        var configuration = requested
        var notice: String?
        for (first, second) in conflicts where first.isActive(in: configuration) && second.isActive(in: configuration) {
            // El que ya estaba activo pierde ante el recién elegido.
            let (loser, winner) = second.isActive(in: previous) ? (second, first) : (first, second)
            notice = loser.turnOff(in: &configuration, because: winner)
        }
        return (configuration, notice)
    }
}
