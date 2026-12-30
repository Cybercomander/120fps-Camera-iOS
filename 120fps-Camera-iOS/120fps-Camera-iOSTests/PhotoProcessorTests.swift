import CoreImage
import Foundation
import ImageIO
import Testing
@testable import _20fps_Camera_iOS

struct PhotoAspectTests {
    @Test(arguments: [
        (CGSize(width: 3024, height: 4032), PhotoAspect.square, CGSize(width: 3024, height: 3024)),
        (CGSize(width: 3024, height: 4032), .sixteenNine, CGSize(width: 2268, height: 4032)),
        (CGSize(width: 4032, height: 3024), .sixteenNine, CGSize(width: 4032, height: 2268)),
        (CGSize(width: 4032, height: 3024), .fourThree, CGSize(width: 4032, height: 3024)),
    ])
    func cropsAroundTheCenter(size: CGSize, aspect: PhotoAspect, expected: CGSize) {
        let crop = aspect.crop(in: size)
        #expect(crop.size == expected)
        #expect(crop.midX == size.width / 2 && crop.midY == size.height / 2)
    }
}

struct PhotoProcessorTests {
    /// Foto horizontal girada por EXIF, como la guarda el sensor, con mapa HDR.
    private func photo() throws -> Data {
        let image = CIImage(color: .red).cropped(to: CGRect(x: 0, y: 0, width: 400, height: 300)).settingProperties([
            kCGImagePropertyOrientation as String: 6,
            kCGImagePropertyExifDictionary as String: [kCGImagePropertyExifISOSpeedRatings as String: [320]],
        ])
        let color = CIColor(red: 3, green: 0, blue: 0, colorSpace: CGColorSpace(name: CGColorSpace.extendedLinearDisplayP3)!)!
        let bright = CIImage(color: color).cropped(to: image.extent)
        return try #require(CIContext().jpegRepresentation(of: image, colorSpace: CGColorSpace(name: CGColorSpace.displayP3)!, options: [.hdrImage: bright]))
    }

    private func headroom(_ data: Data) -> Float { CIImage(data: data, options: [.expandToHDR: true])?.contentHeadroom ?? 0 }

    @Test(arguments: [false, true]) func croppingKeepsMetadataAndHDR(jpeg: Bool) throws {
        let source = try photo()
        let result = try PhotoProcessor.crop(source, to: .square, jpeg: jpeg)
        let image = try #require(CIImage(data: result))
        #expect(image.extent.size == CGSize(width: 300, height: 300))
        #expect(image.properties[kCGImagePropertyOrientation as String] as? Int == 6)
        let exif = try #require(image.properties[kCGImagePropertyExifDictionary as String] as? [String: Any])
        #expect(exif[kCGImagePropertyExifISOSpeedRatings as String] as? [Int] == [320])
        #if !targetEnvironment(simulator) // El simulador no escribe mapas HDR.
        #expect(headroom(source) > 1 && headroom(result) > 1)
        #endif
    }

    @Test func aPhotoWithoutDepthIsSavedAsTaken() throws {
        var configuration = CameraConfiguration(mode: .photo)
        configuration.portrait = true
        let source = PhotoCapture(data: try photo())
        let result = PhotoProcessor.finish(source, configuration)
        #expect(result.data == source.data)
        #expect(result.notice == "Se guardó sin desenfoque: acércate o busca más luz.")
    }

    @Test func aSmallerPhotoThanChosenIsExplained() throws {
        var configuration = CameraConfiguration(mode: .photo)
        configuration.photoSize = .mp48
        #expect(PhotoProcessor.finish(PhotoCapture(data: try photo()), configuration).notice == "Con poca luz, iOS guardó 12 MP.")
    }

    @Test func aMissingLiveVideoIsExplained() throws {
        var configuration = CameraConfiguration(mode: .photo)
        configuration.live = true
        #expect(PhotoProcessor.finish(PhotoCapture(data: try photo()), configuration).notice == "Se guardó la foto sin Live.")
    }
}

struct PhotoSettingsTests {
    /// Lo que no cambia la sesión no debe apagar la vista previa.
    @Test func timerAndAspectDoNotRestartTheCamera() {
        let before = CameraConfiguration(mode: .photo)
        var after = before
        (after.timer, after.aspect, after.jpeg, after.grid) = (3, .square, true, true)
        #expect(after.session == before.session)
        after.live = true
        #expect(after.session != before.session)
    }

    @Test func theFrontCameraNeverAsksForFortyEight() {
        var configuration = CameraConfiguration(isFront: true, mode: .photo)
        configuration.photoSize = .mp48
        #expect(configuration.effective.photoSize == .mp12)
    }
}
