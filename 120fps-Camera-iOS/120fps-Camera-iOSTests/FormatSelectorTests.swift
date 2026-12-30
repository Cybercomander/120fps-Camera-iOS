import Foundation
import Testing
@testable import _20fps_Camera_iOS

/// Pruebas sobre los formatos que reporta un iPhone 17 real.
struct FormatSelectorTests {
    private final class BundleToken {}

    private func iphone17() throws -> [FormatDescriptor] {
        let url = try #require(Bundle(for: BundleToken.self).url(forResource: "iphone17-formats", withExtension: "json"))
        return try JSONDecoder().decode([FormatDescriptor].self, from: Data(contentsOf: url))
    }

    @Test func defaultIs1080p120H264SDR() {
        let configuration = CameraConfiguration()
        #expect(configuration.resolution == .hd1080)
        #expect(configuration.fps == 120)
        #expect(configuration.codec == .h264)
        #expect(!configuration.hdr && !configuration.action && !configuration.isFront)
    }

    @Test(arguments: [false, true]) func finds1080p120(isFront: Bool) throws {
        let format = try #require(FormatSelector.best(for: CameraConfiguration(isFront: isFront), in: iphone17()))
        #expect(format.width == 1920 && format.height == 1080)
        #expect(format.maxFPS == 120)
        #expect(format.isFront == isFront)
        #expect(format.deviceType.hasSuffix("WideAngleCamera") && !format.deviceType.hasSuffix("UltraWideCamera"))
    }

    @Test func ultraWideReaches120() throws {
        let format = try #require(FormatSelector.best(for: CameraConfiguration(ultraWide: true), in: iphone17()))
        #expect(format.deviceType.hasSuffix("UltraWideCamera") && format.maxFPS == 120)
    }

    @Test func defaultNeedsNoChanges() throws {
        let result = FormatSelector.resolve(CameraConfiguration(), in: try iphone17())
        #expect(result.configuration == CameraConfiguration())
        #expect(result.notice == nil)
    }

    @Test func fourKLowersToSixtyAndSaysSo() throws {
        let result = FormatSelector.resolve(CameraConfiguration(resolution: .uhd4K), in: try iphone17())
        #expect(result.configuration.resolution == .uhd4K)
        #expect(result.configuration.fps == 60)
        #expect(result.notice == "4K no admite 120 fps en este iPhone; se usan 60 fps.")
    }

    @Test func hdrSwitchesToHEVCAndLowersToSixty() throws {
        let result = FormatSelector.resolve(CameraConfiguration(hdr: true), in: try iphone17())
        #expect(result.configuration.codec == .hevc)
        #expect(result.configuration.fps == 60)
        #expect(result.notice == "HDR no admite 120 fps en este iPhone; se usan 60 fps.")
    }

    @Test func actionLowersToSixty() throws {
        let result = FormatSelector.resolve(CameraConfiguration(action: true), in: try iphone17())
        #expect(result.configuration.fps == 60)
        #expect(result.notice == "Acción no admite 120 fps en este iPhone; se usan 60 fps.")
    }

    @Test func noFormatsMeansNoChoice() {
        #expect(FormatSelector.best(for: CameraConfiguration(), in: []) == nil)
        let result = FormatSelector.resolve(CameraConfiguration(), in: [])
        #expect(result.configuration == CameraConfiguration())
        #expect(result.notice == "Este ajuste no está disponible en este iPhone.")
    }

    @Test func configurationSurvivesEncoding() throws {
        let configuration = CameraConfiguration(resolution: .hd720, fps: 30, codec: .hevc, hdr: true, isFront: true)
        let decoded = try JSONDecoder().decode(CameraConfiguration.self, from: JSONEncoder().encode(configuration))
        #expect(decoded == configuration)
    }

    @Test func oldSettingsSurviveTheUpdate() throws {
        let saved = #"{"resolution":"uhd4K","fps":60,"codec":"hevc","hdr":true,"action":false,"isFront":true,"ultraWide":false}"#
        let decoded = try JSONDecoder().decode(CameraConfiguration.self, from: Data(saved.utf8))
        #expect(decoded == CameraConfiguration(resolution: .uhd4K, fps: 60, codec: .hevc, hdr: true, isFront: true))
        #expect(decoded.mode == .video && !decoded.dual)
        #expect(decoded.kind == .normal && decoded.photoSize == .mp12 && decoded.macro && decoded.mirrorFront && !decoded.location)
    }

    @Test(arguments: [false, true]) func dualUses1080p60OnBothCameras(ultraWide: Bool) throws {
        let configuration = CameraConfiguration(resolution: .uhd4K, fps: 120, hdr: true, ultraWide: ultraWide)
        let pair = try #require(FormatSelector.dualPair(for: configuration, in: iphone17()))
        for format in [pair.back, pair.front] {
            #expect(format.width == 1920 && format.height == 1080 && format.maxFPS == 60 && format.supportsMultiCam)
            #expect(format.pixelFormat == "420v" && format.stabilizationModes.contains(2))
        }
        #expect(!pair.back.isFront && pair.front.isFront)
        #expect(!pair.back.isBinned && pair.front.isBinned)
        #expect(pair.back.deviceType.hasSuffix("UltraWideCamera") == ultraWide)
    }

    @Test(arguments: [false, true]) func cineNeverExceedsItsFrameRate(isFront: Bool) throws {
        let configuration = CameraConfiguration(fps: 120, isFront: isFront, mode: .cine).effective
        let format = try #require(FormatSelector.best(for: configuration, in: iphone17()))
        #expect(configuration.fps == 30 && format.cinematicMaxFPS == 30)
        #expect(FormatSelector.best(for: CameraConfiguration(fps: 60, mode: .cine), in: try iphone17()) == nil)
    }

    @Test func otherModesKeepTheVideoSettings() {
        var configuration = CameraConfiguration(hdr: true, action: true)
        configuration.dual = true
        #expect(configuration.effective.fps == 60 && !configuration.effective.hdr)
        configuration.mode = .cine
        #expect(configuration.effective.fps == 30)
        configuration.mode = .video
        configuration.dual = false
        #expect(configuration.effective == CameraConfiguration(hdr: true, action: true))
    }
}
