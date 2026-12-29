import AVFoundation
import CoreImage
import Testing
@testable import _20fps_Camera_iOS

struct DeviceTurnTests {
    @Test func gravityTellsHowThePhoneIsHeld() {
        #expect(DeviceTurn(gravityX: 0, y: -1) == .portrait)
        #expect(DeviceTurn(gravityX: 0.1, y: -0.4) == .portrait, "Apuntando hacia arriba sigue en vertical")
        #expect(DeviceTurn(gravityX: -1, y: 0) == .left)
        #expect(DeviceTurn(gravityX: 1, y: 0) == .right)
        #expect(DeviceTurn(gravityX: 0, y: 1) == .upsideDown)
        #expect(DeviceTurn(gravityX: 0.05, y: 0.1) == nil, "Plano: se conserva la posición anterior")
    }

    /// Valores de `RotationCoordinator` con el sensor habitual, y los medidos en el iPhone 17, cuyo sensor frontal es vertical.
    @Test func eachSensorHasItsOwnAngles() {
        let turns: [DeviceTurn] = [.portrait, .left, .right, .upsideDown]
        #expect(turns.map { $0.captureAngle(portrait: 90, isFront: false) } == [90, 0, 180, 270])
        #expect(turns.map { $0.captureAngle(portrait: 90, isFront: true) } == [90, 180, 0, 270])
        #expect(turns.map { $0.captureAngle(portrait: 0, isFront: true) } == [0, 90, 270, 180])
    }
}

struct PiPLayoutTests {
    @Test(arguments: PiPCorner.allCases, [CGSize(width: 1080, height: 1920), CGSize(width: 1920, height: 1080)])
    func staysInsideTheCanvas(corner: PiPCorner, canvas: CGSize) {
        let inset = PiPLayout(canvas: canvas, corner: corner).inset
        #expect(CGRect(origin: .zero, size: canvas).contains(inset))
        #expect(abs(min(inset.width, inset.height) - 324) < 0.001)
        #expect(PiPLayout.corner(nearest: CGPoint(x: inset.midX, y: inset.midY), in: canvas) == corner)
    }
}

private func pixelBuffer(_ size: CGSize) throws -> CVPixelBuffer {
    var buffer: CVPixelBuffer?
    CVPixelBufferCreate(nil, Int(size.width), Int(size.height), kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
                        [kCVPixelBufferIOSurfacePropertiesKey: [:], kCVPixelBufferMetalCompatibilityKey: true] as CFDictionary, &buffer)
    let result = try #require(buffer)
    CVBufferSetAttachment(result, kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_709_2, .shouldPropagate)
    return result
}

struct PiPCompositorTests {
    private let size = CGSize(width: 270, height: 480)

    /// Color promedio de una zona de 4 × 4, con origen arriba a la izquierda.
    private func color(_ image: CIImage, at point: CGPoint) -> [Int] {
        let area = CGRect(x: point.x - 2, y: image.extent.height - point.y - 2, width: 4, height: 4)
        var bytes = [UInt8](repeating: 0, count: 64)
        CIContext(options: [.workingColorSpace: NSNull()]).render(image, toBitmap: &bytes, rowBytes: 16, bounds: area, format: .RGBA8, colorSpace: nil)
        return (0..<3).map { Int(bytes[20 + $0]) }
    }

    @Test(arguments: PiPCorner.allCases) func frontGoesInsideTheInset(corner: PiPCorner) throws {
        let context = CIContext(options: [.workingColorSpace: NSNull()])
        let back = try pixelBuffer(size), front = try pixelBuffer(size), output = try pixelBuffer(size)
        let bounds = CGRect(origin: .zero, size: size)
        context.render(CIImage(color: .red).cropped(to: bounds), to: back, bounds: bounds, colorSpace: nil)
        context.render(CIImage(color: .green).cropped(to: bounds), to: front, bounds: bounds, colorSpace: nil)
        PiPCompositor().render(back: back, front: front, corner: corner, isLandscape: false, into: output)

        let image = CIImage(cvPixelBuffer: output)
        let inset = PiPLayout(canvas: size, corner: corner).inset
        let inside = color(image, at: CGPoint(x: inset.midX, y: inset.midY))
        let outside = color(image, at: CGPoint(x: size.width - inset.midX, y: size.height / 2))
        #expect(inside[1] > 200 && inside[0] < 50, "\(inside)")
        #expect(outside[0] > 200 && outside[1] < 50, "\(outside)")
    }

    /// La frontal llega en espejo. Al guardarla se invierte sobre el eje horizontal de la escena.
    @Test(arguments: [false, true]) func frontIsSavedUnmirrored(isLandscape: Bool) {
        let bounds = CGRect(origin: .zero, size: size)
        let marked = isLandscape ? CGRect(x: 0, y: 240, width: 270, height: 240) : CGRect(x: 0, y: 0, width: 135, height: 480)
        let front = CIImage(color: .green).cropped(to: marked).composited(over: CIImage(color: .blue).cropped(to: bounds))
        let image = PiPCompositor().compose(back: CIImage(color: .red).cropped(to: bounds), front: front, corner: .topLeading, isLandscape: isLandscape)
        let inset = PiPLayout(canvas: size, corner: .topLeading).inset
        let greenSide = isLandscape ? CGPoint(x: inset.midX, y: inset.minY + inset.height * 0.75) : CGPoint(x: inset.minX + inset.width * 0.75, y: inset.midY)
        #expect(color(image, at: greenSide)[1] > 200)
    }
}

struct MovieWriterTests {
    private let size = CGSize(width: 270, height: 480)

    private func writer(at url: URL) throws -> MovieWriter {
        try MovieWriter(url: url, size: size, fps: 60, videoSettings: [AVVideoCodecKey: AVVideoCodecType.h264], audioSettings: nil)
    }

    /// Escribe a la velocidad que acepta el codificador, sin depender del reloj.
    private func append(_ frames: Range<Int>, to writer: MovieWriter, _ buffer: CVPixelBuffer) async throws {
        for index in frames {
            let before = writer.skippedFrames
            writer.append(buffer, at: CMTime(value: CMTimeValue(index), timescale: 60))
            #expect(writer.skippedFrames == before)
            try await Task.sleep(for: .milliseconds(4))
        }
    }

    @Test func writesEveryFrame() async throws {
        let url = URL.temporaryDirectory.appending(path: "\(UUID().uuidString).mov")
        defer { try? FileManager.default.removeItem(at: url) }
        let writer = try writer(at: url)
        try await append(0..<120, to: writer, pixelBuffer(size))
        try await writer.finish()
        let report = try await ClipValidator.validate(url: url, nominalFPS: 60)
        #expect(report.frameCount == 120 && report.droppedFrames == 0)
    }

    @Test func pauseLeavesNoGap() async throws {
        let url = URL.temporaryDirectory.appending(path: "\(UUID().uuidString).mov")
        defer { try? FileManager.default.removeItem(at: url) }
        let writer = try writer(at: url), buffer = try pixelBuffer(size)
        try await append(0..<60, to: writer, buffer)
        writer.pause(at: CMTime(value: 60, timescale: 60))
        try await append(60..<240, to: writer, buffer)
        writer.resume(at: CMTime(value: 240, timescale: 60))
        try await append(240..<300, to: writer, buffer)
        try await writer.finish()
        #expect(abs(writer.seconds - 2) < 0.02)
        let report = try await ClipValidator.validate(url: url, nominalFPS: 60)
        #expect(report.frameCount == 120 && report.droppedFrames == 0)
    }

    /// La estabilización entrega tarde los fotogramas: manda su marca de tiempo, no el momento en que llegan.
    @Test func lateFramesAreKeptOrDroppedByTheirTime() async throws {
        let url = URL.temporaryDirectory.appending(path: "\(UUID().uuidString).mov")
        defer { try? FileManager.default.removeItem(at: url) }
        let begin = CMTime(value: 30, timescale: 60)
        let writer = try MovieWriter(url: url, size: size, fps: 60, videoSettings: [AVVideoCodecKey: AVVideoCodecType.h264], audioSettings: nil, begin: begin)
        writer.stop(at: CMTime(value: 90, timescale: 60))
        try await append(0..<120, to: writer, pixelBuffer(size))
        #expect(!writer.isComplete(at: CMTime(value: 89, timescale: 60)) && writer.isComplete(at: CMTime(value: 90, timescale: 60)))
        try await writer.finish()
        #expect(try await ClipValidator.validate(url: url, nominalFPS: 60).frameCount == 60)
    }

    @Test func audioBeforeTheFirstFrameIsKept() async throws {
        let url = URL.temporaryDirectory.appending(path: "\(UUID().uuidString).mov")
        defer { try? FileManager.default.removeItem(at: url) }
        let audio: [String: Any] = [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 1]
        let writer = try MovieWriter(url: url, size: size, fps: 60, videoSettings: [AVVideoCodecKey: AVVideoCodecType.h264], audioSettings: audio)
        // Un segundo de audio llega completo antes que el primer fotograma.
        for index in 0..<50 { writer.append(audio: try silence(at: CMTime(value: CMTimeValue(index * 960), timescale: 48_000))) }
        try await append(0..<60, to: writer, pixelBuffer(size))
        try await writer.finish()
        let track = try #require(try await AVURLAsset(url: url).loadTracks(withMediaType: .audio).first)
        let range = try await track.load(.timeRange)
        #expect(abs(range.start.seconds) < 0.05 && range.duration.seconds > 0.95)
    }

    private func silence(at time: CMTime) throws -> CMSampleBuffer {
        let format = try CMAudioFormatDescription(audioStreamBasicDescription: .init(
            mSampleRate: 48_000, mFormatID: kAudioFormatLinearPCM, mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked,
            mBytesPerPacket: 2, mFramesPerPacket: 1, mBytesPerFrame: 2, mChannelsPerFrame: 1, mBitsPerChannel: 16, mReserved: 0))
        var block: CMBlockBuffer?
        CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: 1920, blockAllocator: nil, customBlockSource: nil,
                                           offsetToData: 0, dataLength: 1920, flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block)
        let data = try #require(block)
        CMBlockBufferFillDataBytes(with: 0, blockBuffer: data, offsetIntoDestination: 0, dataLength: 1920)
        var sample: CMSampleBuffer?
        CMAudioSampleBufferCreateReadyWithPacketDescriptions(allocator: nil, dataBuffer: data, formatDescription: format, sampleCount: 960,
                                                             presentationTimeStamp: time, packetDescriptions: nil, sampleBufferOut: &sample)
        return try #require(sample)
    }

    @Test func finishingWithoutFramesThrows() async throws {
        let writer = try writer(at: .temporaryDirectory.appending(path: "\(UUID().uuidString).mov"))
        await #expect(throws: CaptureError.self) { try await writer.finish() }
    }
}
