import CoreGraphics

/// Cómo se sostiene el iPhone respecto a la gravedad.
nonisolated enum DeviceTurn: Equatable, Sendable {
    /// `left` y `right` indican hacia dónde apunta la parte superior.
    case portrait, left, right, upsideDown

    /// Gravedad en los ejes de la pantalla. Devuelve `nil` si el iPhone está casi plano: ahí no hay arriba ni abajo.
    init?(gravityX x: Double, y: Double) {
        guard (x * x + y * y).squareRoot() > 0.25 else { return nil }
        if abs(x) > abs(y) { self = x < 0 ? .left : .right } else { self = y < 0 ? .portrait : .upsideDown }
    }

    /// Giro que necesita la imagen de la cámara trasera respecto a la vertical.
    var degrees: CGFloat {
        switch self { case .portrait: 0 case .left: -90 case .right: 90 case .upsideDown: 180 }
    }

    /// Ángulo de captura entre 0 y 270. La cámara frontal mira al lado contrario y gira al revés.
    func captureAngle(portrait: CGFloat, isFront: Bool) -> CGFloat {
        (portrait + (isFront ? -degrees : degrees) + 360).truncatingRemainder(dividingBy: 360)
    }
}
