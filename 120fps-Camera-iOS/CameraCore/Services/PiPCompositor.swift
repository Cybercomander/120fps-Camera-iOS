import CoreImage
import CoreImage.CIFilterBuiltins
import Metal

/// Une ambas cámaras en la GPU: la trasera llena el lienzo y la frontal va en el recuadro.
nonisolated final class PiPCompositor {
    /// Sin gestión de color: ambas cámaras y el archivo comparten el mismo espacio.
    private let context: CIContext
    private var mask: (layout: PiPLayout, image: CIImage)?

    init() {
        let options: [CIContextOption: Any] = [.cacheIntermediates: false, .workingColorSpace: NSNull()]
        context = MTLCreateSystemDefaultDevice().map { CIContext(mtlDevice: $0, options: options) } ?? CIContext(options: options)
    }

    /// Recibe ambas imágenes en vertical y la frontal en espejo, como en pantalla. La frontal se guarda sin espejo:
    /// se invierte sobre el eje horizontal de la escena, que depende de cómo se sostiene el iPhone.
    func compose(back: CIImage, front: CIImage, corner: PiPCorner, isLandscape: Bool) -> CIImage {
        let canvas = back.extent.size
        let layout = PiPLayout(canvas: canvas, corner: corner)
        let inset = layout.inset
        // Core Image mide desde abajo.
        let target = CGRect(x: inset.minX, y: canvas.height - inset.maxY, width: inset.width, height: inset.height)
        let scale = CGSize(width: target.width / front.extent.width, height: target.height / front.extent.height)
        let small = front
            .transformed(by: CGAffineTransform(translationX: -front.extent.midX, y: -front.extent.midY))
            .transformed(by: CGAffineTransform(scaleX: isLandscape ? scale.width : -scale.width,
                                               y: isLandscape ? -scale.height : scale.height))
            .transformed(by: CGAffineTransform(translationX: target.midX, y: target.midY))

        if mask?.layout != layout {
            let shape = CIFilter.roundedRectangleGenerator()
            shape.extent = target
            shape.radius = Float(layout.cornerRadius)
            shape.color = .white
            mask = (layout, shape.outputImage ?? CIImage(color: .white).cropped(to: target))
        }
        let blend = CIFilter.blendWithAlphaMask()
        blend.inputImage = small
        blend.backgroundImage = back
        blend.maskImage = mask?.image
        return (blend.outputImage ?? back).cropped(to: back.extent)
    }

    /// Las marcas de color de la cámara se copian al destino para que la conversión use la misma matriz.
    func render(back: CVPixelBuffer, front: CVPixelBuffer, corner: PiPCorner, isLandscape: Bool, into output: CVPixelBuffer) {
        if let attachments = CVBufferCopyAttachments(back, .shouldPropagate) {
            CVBufferSetAttachments(output, attachments, .shouldPropagate)
        }
        let image = compose(back: CIImage(cvPixelBuffer: back), front: CIImage(cvPixelBuffer: front), corner: corner, isLandscape: isLandscape)
        context.render(image, to: output, bounds: image.extent, colorSpace: nil)
    }

    /// Compila los programas de la GPU antes de grabar; hacerlo en el primer fotograma retrasaría los siguientes.
    func warmUp(size: CGSize) {
        let buffers = (0..<3).compactMap { _ in
            var buffer: CVPixelBuffer?
            CVPixelBufferCreate(nil, Int(size.width), Int(size.height), kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
                                [kCVPixelBufferIOSurfacePropertiesKey: [:] as [String: Any]] as CFDictionary, &buffer)
            return buffer
        }
        guard buffers.count == 3 else { return }
        render(back: buffers[0], front: buffers[1], corner: .topLeading, isLandscape: false, into: buffers[2])
    }

    /// Foto combinada, girada según cómo se sostiene el iPhone.
    func photo(back: Data, front: Data, corner: PiPCorner, orientation: CGImagePropertyOrientation) throws -> Data {
        let options: [CIImageOption: Any] = [.applyOrientationProperty: true]
        guard let backImage = CIImage(data: back, options: options), let frontImage = CIImage(data: front, options: options),
              let space = backImage.colorSpace ?? CGColorSpace(name: CGColorSpace.displayP3) else {
            throw CaptureError("No se pudo tomar la foto.")
        }
        var properties = backImage.properties
        properties[kCGImagePropertyOrientation as String] = 1
        let image = compose(back: backImage, front: frontImage, corner: corner, isLandscape: orientation == .left || orientation == .right)
            .oriented(orientation).settingProperties(properties)
        // Contexto propio: las fotos sí necesitan gestión de color.
        return try CIContext().heif10Representation(of: image, colorSpace: space)
    }
}
