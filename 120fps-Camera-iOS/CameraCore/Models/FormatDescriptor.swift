import AVFoundation

/// Descripción serializable de un formato de cámara. Patrón Adaptador sobre `AVCaptureDevice.Format`.
nonisolated struct FormatDescriptor: Codable, Equatable, Sendable {
    var deviceType: String
    var isFront: Bool
    var width: Int
    var height: Int
    var minFPS: Double
    var maxFPS: Double
    var pixelFormat: String
    var isBinned: Bool
    var supportsHLG: Bool
    var stabilizationModes: [Int]
    var supportsMultiCam: Bool
    /// Sin valor si el formato no admite video cinemático.
    var cinematicMaxFPS: Double?
    /// Sin valor en mediciones anteriores a estos campos.
    var supportsSpatial: Bool?
    var supportsAutoFPS: Bool?
    var supportsFocusTracking: Bool?
    var supportsSmartFraming: Bool?
}

nonisolated extension FormatDescriptor {
    /// Traduce el formato de AVFoundation; las estabilizaciones se consultan modo por modo.
    init(_ format: AVCaptureDevice.Format, deviceType: AVCaptureDevice.DeviceType, isFront: Bool) {
        let size = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
        let ranges = format.videoSupportedFrameRateRanges
        let modes: [AVCaptureVideoStabilizationMode] = [.standard, .cinematic, .cinematicExtended, .cinematicExtendedEnhanced, .lowLatency]
        self.init(deviceType: deviceType.rawValue,
                  isFront: isFront,
                  width: Int(size.width),
                  height: Int(size.height),
                  minFPS: ranges.map(\.minFrameRate).min() ?? 0,
                  maxFPS: ranges.map(\.maxFrameRate).max() ?? 0,
                  pixelFormat: fourCharString(CMFormatDescriptionGetMediaSubType(format.formatDescription)),
                  isBinned: format.isVideoBinned,
                  supportsHLG: format.supportedColorSpaces.contains(.HLG_BT2020),
                  stabilizationModes: modes.filter(format.isVideoStabilizationModeSupported).map(\.rawValue),
                  supportsMultiCam: format.isMultiCamSupported,
                  cinematicMaxFPS: format.isCinematicVideoCaptureSupported ? format.videoFrameRateRangeForCinematicVideo?.maxFrameRate : nil,
                  supportsSpatial: format.isSpatialVideoCaptureSupported,
                  supportsAutoFPS: format.isAutoVideoFrameRateSupported,
                  supportsFocusTracking: format.isContinuousAutoFocusTrackingSupported,
                  supportsSmartFraming: format.isSmartFramingSupported)
    }
}
