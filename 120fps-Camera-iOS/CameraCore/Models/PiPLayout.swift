import CoreGraphics

/// Geometría del recuadro de la cámara frontal, con origen arriba a la izquierda.
/// La usan la vista previa, el video y la foto, para que coincidan.
nonisolated struct PiPLayout: Equatable, Sendable {
    let canvas: CGSize
    let corner: PiPCorner

    private var shortSide: CGFloat { min(canvas.width, canvas.height) }
    var cornerRadius: CGFloat { shortSide * 0.04 }

    /// Conserva la proporción del lienzo al 30 %. Arriba deja libre la barra de accesos.
    var inset: CGRect {
        let size = CGSize(width: canvas.width * 0.3, height: canvas.height * 0.3)
        let margin = shortSide * 0.04
        let isLeading = corner == .topLeading || corner == .bottomLeading
        let isTop = corner == .topLeading || corner == .topTrailing
        return CGRect(x: isLeading ? margin : canvas.width - margin - size.width,
                      y: isTop ? canvas.height * 0.08 : canvas.height - margin - size.height,
                      width: size.width, height: size.height)
    }

    /// Esquina más cercana a un punto del lienzo.
    static func corner(nearest point: CGPoint, in canvas: CGSize) -> PiPCorner {
        switch (point.x < canvas.width / 2, point.y < canvas.height / 2) {
        case (true, true): .topLeading
        case (false, true): .topTrailing
        case (true, false): .bottomLeading
        case (false, false): .bottomTrailing
        }
    }
}
