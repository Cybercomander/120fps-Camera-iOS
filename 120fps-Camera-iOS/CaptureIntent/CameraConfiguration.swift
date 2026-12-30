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

/// Tipo de video del modo VIDEO.
nonisolated enum VideoKind: String, Codable, CaseIterable, Sendable {
    case normal, slow, timelapse, spatial

    var title: String { switch self { case .normal: "NORMAL" case .slow: "LENTA" case .timelapse: "TIME-LAPSE" case .spatial: "ESPACIAL" } }
    var symbol: String { switch self { case .normal: "video" case .slow: "slowmo" case .timelapse: "timelapse" case .spatial: "view.3d" } }
}

/// Proporción de la foto. El valor es el texto de la interfaz.
nonisolated enum PhotoAspect: String, Codable, CaseIterable, Sendable { case fourThree = "4:3", sixteenNine = "16:9", square = "1:1" }

/// Resolución de la foto en megapixeles.
nonisolated enum PhotoSize: Int, Codable, CaseIterable, Sendable {
    case mp12 = 12, mp24 = 24, mp48 = 48

    /// La cámara frontal entrega 18 MP donde la trasera da 24.
    func title(isFront: Bool) -> String { isFront && self == .mp24 ? "18" : "\(rawValue)" }
}

/// Encuadre de la cámara frontal, que puede tomar fotos horizontales con el iPhone en vertical.
nonisolated enum FrontFraming: String, Codable, CaseIterable, Sendable {
    case auto, portrait, landscape

    var title: String { switch self { case .auto: "AUTO" case .portrait: "VERTICAL" case .landscape: "HORIZONTAL" } }
}

nonisolated enum AudioMode: String, Codable, CaseIterable, Sendable {
    case spatial, stereo, mono

    var title: String { switch self { case .spatial: "Espacial" case .stereo: "Estéreo" case .mono: "Mono" } }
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

    // VIDEO
    var kind = VideoKind.normal
    var slowFPS = 240
    var timelapseSpeed = 15
    var audio = AudioMode.spatial
    var windReduction = true
    var audioZoom = true
    var enhancedStabilization = false
    var lockWhiteBalance = false
    var autoFPS = false

    // FOTO
    var portrait = false
    var portraitAperture: Float = 4
    var live = false
    var aspect = PhotoAspect.fourThree
    var timer = 0
    var photoSize = PhotoSize.mp12
    var macro = true
    var framing = FrontFraming.portrait
    var jpeg = false
    var lensCorrection = true
    var fastShooting = true
    var location = false
    var scansQR = true

    // General
    var grid = false
    var level = false
    var mirrorFront = true
    var smudgeHints = true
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
        kind = try read(.kind, kind)
        slowFPS = try read(.slowFPS, slowFPS)
        timelapseSpeed = try read(.timelapseSpeed, timelapseSpeed)
        audio = try read(.audio, audio)
        windReduction = try read(.windReduction, windReduction)
        audioZoom = try read(.audioZoom, audioZoom)
        enhancedStabilization = try read(.enhancedStabilization, enhancedStabilization)
        lockWhiteBalance = try read(.lockWhiteBalance, lockWhiteBalance)
        autoFPS = try read(.autoFPS, autoFPS)
        portrait = try read(.portrait, portrait)
        portraitAperture = try read(.portraitAperture, portraitAperture)
        live = try read(.live, live)
        aspect = try read(.aspect, aspect)
        timer = try read(.timer, timer)
        photoSize = try read(.photoSize, photoSize)
        macro = try read(.macro, macro)
        framing = try read(.framing, framing)
        jpeg = try read(.jpeg, jpeg)
        lensCorrection = try read(.lensCorrection, lensCorrection)
        fastShooting = try read(.fastShooting, fastShooting)
        location = try read(.location, location)
        scansQR = try read(.scansQR, scansQR)
        grid = try read(.grid, grid)
        level = try read(.level, level)
        mirrorFront = try read(.mirrorFront, mirrorFront)
        smudgeHints = try read(.smudgeHints, smudgeHints)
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

    var isDual: Bool { mode == .video && dual && kind == .normal }

    var isSpatial: Bool { mode == .video && kind == .spatial }
    var isTimelapse: Bool { mode == .video && kind == .timelapse }
    /// iOS baja los fps con poca luz, solo hasta 60 fps y con una cámara.
    var variesFrameRate: Bool { autoFPS && mode == .video && kind == .normal && !dual && fps <= 60 }

    /// Cámara trasera dual virtual, que cambia de lente sola. Los 48 MP solo existen en cada lente por separado.
    var usesDualLens: Bool { !effective.isFront && (mode == .cine || isSpatial || (mode == .photo && photoSize != .mp48)) }

    /// Solo lo que obliga a rehacer la sesión de captura. Lo demás se aplica sin apagar la vista previa.
    var session: CameraConfiguration {
        var result = CameraConfiguration()
        (result.mode, result.isFront, result.ultraWide, result.smudgeHints) = (mode, isFront, ultraWide, smudgeHints)
        (result.audio, result.windReduction, result.audioZoom) = (audio, windReduction, audioZoom)
        if mode == .photo {
            (result.portrait, result.photoSize, result.live) = (portrait, photoSize, live)
            (result.macro, result.lensCorrection, result.fastShooting) = (macro, lensCorrection, fastShooting)
            result.scansQR = scansQR
        } else {
            (result.resolution, result.fps, result.codec, result.hdr, result.action) = (resolution, fps, codec, hdr, action)
            (result.kind, result.enhancedStabilization, result.autoFPS) = (kind, enhancedStabilization, autoFPS)
        }
        return result
    }

    /// Lo que se aplica a la cámara en el modo actual. Los ajustes de VIDEO quedan intactos para volver a ellos.
    var effective: CameraConfiguration {
        var result = self
        if isDual {
            result.resolution = .hd1080
            result.fps = 60
            result.hdr = false
            result.action = false
            result.isFront = false
        } else if mode == .video, kind != .normal {
            (result.hdr, result.action, result.codec) = (false, false, .hevc)
            switch kind {
            case .slow:
                result.resolution = .hd1080
                result.fps = isFront ? 120 : slowFPS
            case .spatial:
                (result.resolution, result.fps, result.isFront, result.ultraWide) = (.hd1080, 30, false, false)
            default: result.fps = 30
            }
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
            // La cámara frontal llega a 18 MP.
            if isFront, photoSize == .mp48 { result.photoSize = .mp12 }
        }
        return result
    }
}
