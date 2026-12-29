import Foundation

/// Modos de la barra inferior.
nonisolated enum CaptureMode: String, Codable, CaseIterable, Sendable {
    case cine, video, photo

    var title: String { switch self { case .cine: "CINE" case .video: "VIDEO" case .photo: "FOTO" } }
}

/// Esquina del recuadro de la cámara frontal en captura dual.
nonisolated enum PiPCorner: String, Codable, CaseIterable, Sendable {
    case topLeading, topTrailing, bottomLeading, bottomTrailing
}

/// Ajustes elegidos por el usuario. Patrón: objeto de valor persistible.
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
    var mode = CaptureMode.video
    var dual = false
    var pipCorner = PiPCorner.topLeading
    /// CINE guarda su propio formato para no cambiar el de VIDEO.
    var cineFPS = 30
    var cineResolution = Resolution.hd1080
    var cineHDR = false
    /// Apertura simulada de CINE; sin valor usa la que recomienda el formato.
    var aperture: Float?
}

nonisolated extension CameraConfiguration {
    /// Los campos que falten toman su valor inicial, para que una actualización no borre los ajustes guardados.
    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        func read<Value: Decodable>(_ key: CodingKeys, _ initial: Value) throws -> Value {
            try values.decodeIfPresent(Value.self, forKey: key) ?? initial
        }
        self.init()
        resolution = try read(.resolution, resolution)
        fps = try read(.fps, fps)
        codec = try read(.codec, codec)
        hdr = try read(.hdr, hdr)
        action = try read(.action, action)
        isFront = try read(.isFront, isFront)
        ultraWide = try read(.ultraWide, ultraWide)
        mode = try read(.mode, mode)
        dual = try read(.dual, dual)
        pipCorner = try read(.pipCorner, pipCorner)
        cineFPS = try read(.cineFPS, cineFPS)
        cineResolution = try read(.cineResolution, cineResolution)
        cineHDR = try read(.cineHDR, cineHDR)
        aperture = try values.decodeIfPresent(Float.self, forKey: .aperture)
    }

    // MARK: - Formato del modo actual, para que el panel FORMATO sirva en VIDEO y CINE.

    mutating func setResolution(_ value: Resolution) { if mode == .cine { cineResolution = value } else { resolution = value } }
    mutating func setFPS(_ value: Int) { if mode == .cine { cineFPS = value } else { fps = value } }
    mutating func setHDR(_ value: Bool) {
        if mode == .cine { cineHDR = value } else {
            hdr = value
            if !value { codec = .h264 }
        }
    }

    var isDual: Bool { mode == .video && dual }

    /// Lo que se aplica a la cámara en el modo actual. Los ajustes de VIDEO quedan intactos para volver a ellos.
    var effective: CameraConfiguration {
        var result = self
        if isDual {
            result.resolution = .hd1080
            result.fps = 60
            result.hdr = false
            result.action = false
            result.isFront = false
        } else if mode == .cine {
            result.resolution = cineResolution
            result.fps = cineFPS
            result.hdr = cineHDR
            if cineHDR { result.codec = .hevc }
            result.action = false
            result.ultraWide = false
        } else if mode == .photo {
            result.hdr = false
            result.action = false
        }
        return result
    }
}
