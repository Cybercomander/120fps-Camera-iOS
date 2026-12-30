import Foundation
import Testing
@testable import _20fps_Camera_iOS

struct PhotoRulesTests {
    private func resolve(_ before: (inout CameraConfiguration) -> Void,
                         _ change: (inout CameraConfiguration) -> Void) -> (configuration: CameraConfiguration, notice: String?) {
        var previous = CameraConfiguration(mode: .photo)
        before(&previous)
        var wanted = previous
        change(&wanted)
        return PhotoRules.resolve(wanted, from: previous)
    }

    @Test func lastChoiceWins() {
        let result = resolve({ $0.live = true }) { $0.photoSize = .mp48 }
        #expect(result.configuration.photoSize == .mp48 && !result.configuration.live)
        #expect(result.notice == "Live se apagó: no admite 48 MP.")
    }

    @Test func portraitTurnsLiveOffAndUsesTwelveMegapixels() {
        let live = resolve({ $0.live = true }) { $0.portrait = true }
        #expect(live.configuration.portrait && !live.configuration.live)
        #expect(live.notice == "Live se apagó: no admite Retrato.")
        for size in [PhotoSize.mp24, .mp48] {
            let result = resolve({ $0.photoSize = size }) { $0.portrait = true }
            #expect(result.configuration.portrait && result.configuration.photoSize == .mp12)
            #expect(result.notice == "Cambió a 12 MP: Retrato no admite \(size.rawValue) MP.")
        }
    }

    @Test(arguments: [PhotoSize.mp24, .mp48]) func aLargerSizeTurnsPortraitOff(size: PhotoSize) {
        let result = resolve({ $0.portrait = true }) { $0.photoSize = size }
        #expect(result.configuration.photoSize == size && !result.configuration.portrait)
    }

    @Test(arguments: [PhotoAspect.sixteenNine, .square]) func croppingTurnsLiveOff(aspect: PhotoAspect) {
        let result = resolve({ $0.live = true }) { $0.aspect = aspect }
        #expect(result.configuration.aspect == aspect && !result.configuration.live)
        #expect(result.notice == "Live se apagó: no admite \(aspect.rawValue).")
    }

    @Test func liveUndoesWhatItCannotUse() {
        #expect(!resolve({ $0.portrait = true }) { $0.live = true }.configuration.portrait)
        let result = resolve({ $0.aspect = .square; $0.photoSize = .mp48 }) { $0.live = true }
        #expect(result.configuration == { var c = CameraConfiguration(mode: .photo); c.live = true; return c }())
        #expect(resolve({ $0.photoSize = .mp24 }) { $0.live = true }.configuration.photoSize == .mp24)
    }

    /// Los 24 MP llegan como foto provisional que termina Fotos: la app no puede recortarla.
    @Test func twentyFourMegapixelsAreNeverCropped() {
        #expect(resolve({ $0.photoSize = .mp24 }) { $0.aspect = .square }.configuration.photoSize == .mp12)
        #expect(resolve({ $0.aspect = .square }) { $0.photoSize = .mp24 }.configuration.aspect == .fourThree)
        #expect(resolve({ $0.aspect = .square }) { $0.photoSize = .mp48 }.configuration.aspect == .square)
    }

    @Test func compatibleSettingsStaySilent() {
        #expect(resolve({ $0.portrait = true }) { $0.aspect = .square }.notice == nil)
    }
}

@MainActor
struct ControlsPerModeTests {
    @Test func eachModeShowsOnlyItsControls() {
        let video = CameraControl.controls(for: .video, isFront: false, isPortrait: false)
        #expect(video.contains(.dualCapture) && video.contains(.format) && !video.contains(.aperture))
        let cine = CameraControl.controls(for: .cine, isFront: false, isPortrait: false)
        #expect(cine.contains(.aperture) && !cine.contains(.action))
        #expect(!CameraControl.controls(for: .photo, isFront: false, isPortrait: false).contains(.format))
    }

    @Test func reorderingSkipsHiddenControls() {
        #expect(CameraControl.moving(.format, by: -1, in: "flash,action,format", visible: [.flash, .format]) == "format,flash,action")
    }
}
