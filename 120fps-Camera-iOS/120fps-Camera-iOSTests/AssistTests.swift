import AVFoundation
import CoreLocation
import Foundation
import ImageIO
import Testing
@testable import _20fps_Camera_iOS

struct AssistTests {
    @Test(arguments: ["tel:5512345678", "javascript:alert(1)", "texto suelto", "https://", "WIFI:S:casa;;", "file:///etc/passwd"])
    func onlyWebPagesCanBeOpened(text: String) { #expect(LinkFilter.url(from: text) == nil) }

    @Test func webPagesKeepTheirDomain() { #expect(LinkFilter.url(from: "HTTPS://www.apple.com/mx")?.host() == "www.apple.com") }

    @Test func onePersonShowsOneBox() {
        let area = CGRect(x: 0, y: 0, width: 0.1, height: 0.1)
        let subjects = MetadataDelegate.subjects(in: [
            (id: 1, group: 7, type: .humanBody, area: area, isFocused: true), (id: 2, group: 7, type: .face, area: area, isFocused: false),
            (id: 3, group: -1, type: .dogBody, area: area, isFocused: false), (id: -1, group: -1, type: .face, area: area, isFocused: false),
        ])
        #expect(subjects == [Subject(id: 2, area: area, isFocused: true), Subject(id: 3, area: area, isFocused: false)])
    }

    @Test(arguments: [(0.0, -1.0, 0.0), (1, 0, 0), (-1, 0, 0), (sin(0.1), -cos(0.1), 0.1 * 180 / .pi)])
    func tiltIsMeasuredFromTheNearestSide(x: Double, y: Double, degrees: Double) throws {
        #expect(abs(abs(try #require(Horizon.tilt(gravityX: x, y: y))) - degrees) < 0.01)
    }

    /// Con el iPhone girado en sentido antihorario, el horizonte se ve girado en sentido horario la misma cantidad.
    @Test(arguments: [10.0, -10, 80, 100, -100, 170]) func theLevelLineFollowsTheHorizon(degrees: Double) throws {
        let (x, y) = (-sin(degrees * .pi / 180), -cos(degrees * .pi / 180))
        let line = Horizon.lineDegrees(tilt: try #require(Horizon.tilt(gravityX: x, y: y)), try #require(DeviceTurn(gravityX: x, y: y)))
        // Una línea se ve igual tras media vuelta.
        #expect(abs(remainder(line - degrees, 180)) < 0.01)
    }

    @Test func aTapPicksTheSmallestSubject() {
        func subject(_ id: Int) -> Subject { Subject(id: id, area: .zero, isFocused: false) }
        let boxes = [(subject: subject(1), area: CGRect(x: 0, y: 0, width: 200, height: 200)), (subject: subject(2), area: CGRect(x: 50, y: 50, width: 44, height: 44))]
        #expect(Subject.touched(at: CGPoint(x: 60, y: 60), in: boxes)?.id == 2)
        #expect(Subject.touched(at: CGPoint(x: 150, y: 150), in: boxes)?.id == 1)
        #expect(Subject.touched(at: CGPoint(x: 300, y: 10), in: boxes) == nil)
    }

    @MainActor @Test(arguments: [true, false]) func locationTurnsOffWithoutPermission(isAllowed: Bool) async throws {
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        var saved = CameraConfiguration()
        saved.location = true
        defaults.set(try JSONEncoder().encode(saved), forKey: "configuration")
        let model = CameraModel(state: .ready, defaults: defaults, locate: { isAllowed })
        await model.resumeLocation()
        #expect(model.configuration.location == isAllowed)
        #expect(model.notice == (isAllowed ? nil : "Ubicación se apagó: falta el permiso."))
    }

    @Test func aFlatIPhoneHasNoTilt() { #expect(Horizon.tilt(gravityX: 0.05, y: 0.05) == nil) }

    @Test func locationIsWrittenForPhotosAndVideos() async throws {
        let location = CLLocation(latitude: 19.4326, longitude: -99.1332)
        let gps = try #require(location.photoMetadata[kCGImagePropertyGPSDictionary as String] as? [String: Any])
        #expect(gps[kCGImagePropertyGPSLongitude as String] as? Double == 99.1332 && gps[kCGImagePropertyGPSLongitudeRef as String] as? String == "W")
        let text = try await location.movieMetadata.load(.value).map { "\($0)" }
        #expect(text == "+19.4326-099.1332/")
    }
}
