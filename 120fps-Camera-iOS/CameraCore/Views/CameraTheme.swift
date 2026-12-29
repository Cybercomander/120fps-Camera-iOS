import SwiftUI

/// Colores y medidas en puntos, tomados de la app Cámara en un iPhone 17 (lienzo de 402 × 874).
enum CameraTheme {
    static let canvas = CGSize(width: 402, height: 874)
    static let preview = CGRect(x: 0, y: 61, width: 402, height: 715)
    /// Encuadre 4:3 del modo FOTO.
    static let photoPreview = CGRect(x: 0, y: 112, width: 402, height: 536)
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
    static let panel = CGRect(x: 8, y: 551, width: 386, height: 313)
    static let panelRadius: CGFloat = 56
    static let columns: [CGFloat] = [86, 201, 316]
}
