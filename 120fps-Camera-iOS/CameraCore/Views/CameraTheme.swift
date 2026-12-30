import SwiftUI

/// Colores y medidas en puntos, tomados de la app Cámara en un iPhone 17 (lienzo de 402 × 874).
enum CameraTheme {
    static let canvas = CGSize(width: 402, height: 874)
    static let preview = CGRect(x: 0, y: 61, width: 402, height: 715)
    /// Encuadre 4:3 del modo FOTO.
    static let photoPreview = CGRect(x: 0, y: 112, width: 402, height: 536)
    /// La foto conserva el ancho de la pantalla; 16:9 ocupa el mismo lugar que el video.
    static func photoArea(_ aspect: PhotoAspect, isLandscape: Bool) -> CGRect {
        if aspect == .sixteenNine, !isLandscape { return preview }
        let height: CGFloat = switch aspect {
        case .fourThree: isLandscape ? 302 : photoPreview.height
        case .sixteenNine: 226
        case .square: 402
        }
        return CGRect(x: 0, y: photoPreview.midY - height / 2, width: 402, height: height)
    }
    static let accent = Color.yellow
    static let record = Color.red

    static let topBarY: CGFloat = 85
    static let topItemWidth: CGFloat = 44
    static let zoomY: CGFloat = 628
    static let shutter = CGPoint(x: 201, y: 720)
    static let shutterSize: CGFloat = 80
    static let dots = CGPoint(x: 344, y: 720)
    static let pause = CGPoint(x: 58, y: 720)
    static let bottomY: CGFloat = 816
    static let sideButton: CGFloat = 47
    /// Alto para tres filas completas: AJUSTES debe verse sin desplazar.
    static let panel = CGRect(x: 8, y: 456, width: 386, height: 408)
    static let panelRadius: CGFloat = 56
    static let columns: [CGFloat] = [86, 201, 316]
}
