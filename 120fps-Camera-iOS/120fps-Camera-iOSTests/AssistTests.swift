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

    @Test func aFlatIPhoneHasNoTilt() { #expect(Horizon.tilt(gravityX: 0.05, y: 0.05) == nil) }

    @Test func locationIsWrittenForPhotosAndVideos() throws {
        let location = CLLocation(latitude: 19.4326, longitude: -99.1332)
        let gps = try #require(location.photoMetadata[kCGImagePropertyGPSDictionary as String] as? [String: Any])
        #expect(gps[kCGImagePropertyGPSLongitude as String] as? Double == 99.1332 && gps[kCGImagePropertyGPSLongitudeRef as String] as? String == "W")
        let text = location.movieMetadata.value.map { "\($0)" }
        #expect(text == "+19.4326-099.1332/")
    }
}
