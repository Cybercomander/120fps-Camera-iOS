import CoreImage
import ImageIO

nonisolated extension PhotoAspect {
    /// Recorte centrado con lados pares. Compara lado largo con lado corto, así que sirve para fotos verticales y horizontales.
    func crop(in size: CGSize) -> CGRect {
        let (long, short) = (max(size.width, size.height), min(size.width, size.height))
        let (newLong, newShort): (CGFloat, CGFloat) = switch self {
        case .fourThree: (long, short)
        case .sixteenNine: (long, min(short, long * 9 / 16))
        case .square: (short, short)
        }
        func even(_ value: CGFloat) -> CGFloat { (value / 2).rounded(.down) * 2 }
        let result = size.width >= size.height ? CGSize(width: even(newLong), height: even(newShort))
            : CGSize(width: even(newShort), height: even(newLong))
        return CGRect(x: (size.width - result.width) / 2, y: (size.height - result.height) / 2, width: result.width, height: result.height)
    }
}

/// Desenfoque y recorte de fotos con Core Image. Conserva EXIF y orientación.
nonisolated enum PhotoProcessor {
    private static let context = CIContext()

    /// Aplica los ajustes que la cámara no hace sola. Si uno falla, entrega la foto como estaba y lo explica.
    static func finish(_ photo: PhotoCapture, _ configuration: CameraConfiguration) -> PhotoCapture {
        var result = photo
        if configuration.live, photo.livePhoto == nil { result.notice = "Se guardó la foto sin Live." }
        if configuration.photoSize == .mp48, let size = CIImage(data: photo.data)?.extent.size, size.width * size.height < 40_000_000 {
            result.notice = "Con poca luz, iOS guardó 12 MP."
        }
        if configuration.portrait {
            do { result.data = try portrait(result.data, aperture: configuration.portraitAperture, jpeg: configuration.jpeg) } catch {
                result.notice = "Se guardó sin desenfoque: acércate o busca más luz."
            }
        }
        if configuration.aspect != .fourThree, !photo.isProxy {
            do { result.data = try crop(result.data, to: configuration.aspect, jpeg: configuration.jpeg) } catch {
                result.notice = "No se pudo recortar: se guardó en 4:3."
            }
        }
        return result
    }

    static func crop(_ data: Data, to aspect: PhotoAspect, jpeg: Bool) throws -> Data {
        guard let image = CIImage(data: data) else { throw CaptureError("La foto no se puede leer.") }
        let area = aspect.crop(in: image.extent.size)
        var options: [CIImageRepresentationOption: Any] = [:]
        // Core Image calcula de nuevo el mapa HDR a partir de la versión con brillo completo.
        if let hdr = CIImage(data: data, options: [.expandToHDR: true]), hdr.contentHeadroom > 1 { options[.hdrImage] = cut(hdr, area) }
        return try encode(cut(image, area), properties: image.properties, jpeg: jpeg, options)
    }

    /// Desenfoca el fondo con la profundidad incrustada en la foto.
    /// shortcut: el resultado no lleva mapa HDR, conviene agregarlo si el retrato se ve apagado junto a las demás fotos.
    static func portrait(_ data: Data, aperture: Float, jpeg: Bool) throws -> Data {
        guard let image = CIImage(data: data), CIImage(data: data, options: [.auxiliaryDisparity: true]) != nil,
              let filter = context.depthBlurEffectFilter(forImageData: data, options: nil) else {
            throw CaptureError("La foto no tiene profundidad.")
        }
        filter.setValue(aperture, forKey: "inputAperture")
        guard let output = filter.outputImage else { throw CaptureError("No se pudo desenfocar.") }
        return try encode(output.cropped(to: image.extent), properties: image.properties, jpeg: jpeg)
    }

    private static func cut(_ image: CIImage, _ area: CGRect) -> CIImage {
        image.cropped(to: area).transformed(by: CGAffineTransform(translationX: -area.minX, y: -area.minY))
    }

    private static func encode(_ image: CIImage, properties: [String: Any], jpeg: Bool,
                               _ extra: [CIImageRepresentationOption: Any] = [:]) throws -> Data {
        let image = image.settingProperties(properties)
        let color = CGColorSpace(name: CGColorSpace.displayP3)!
        var options = extra
        options[CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String)] = 0.9
        let data = jpeg ? context.jpegRepresentation(of: image, colorSpace: color, options: options)
            : context.heifRepresentation(of: image, format: .RGBA8, colorSpace: color, options: options)
        guard let data else { throw CaptureError("No se pudo guardar la foto.") }
        return data
    }
}
