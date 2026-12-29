import Foundation

/// Ajustes de grabación elegidos por el usuario. Patrón: objeto de valor persistible.
nonisolated struct CameraConfiguration: Codable, Equatable, Sendable {
    enum Resolution: String, Codable, CaseIterable, Sendable {
        case hd720, hd1080, uhd4K

        var width: Int { switch self { case .hd720: 1280 case .hd1080: 1920 case .uhd4K: 3840 } }
        var height: Int { switch self { case .hd720: 720 case .hd1080: 1080 case .uhd4K: 2160 } }
        var title: String { switch self { case .hd720: "720p" case .hd1080: "1080p" case .uhd4K: "4K" } }
        /// Texto corto de la interfaz, como en la app Cámara.
        var shortTitle: String { switch self { case .hd720: "720" case .hd1080: "HD" case .uhd4K: "4K" } }
    }

    enum Codec: String, Codable, Sendable { case h264, hevc }

    static let frameRates = [24, 25, 30, 60, 120]

    var resolution = Resolution.hd1080
    var fps = 120
    var codec = Codec.h264
    var hdr = false
    var action = false
    var isFront = false
    var ultraWide = false
}
