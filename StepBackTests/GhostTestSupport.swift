import AVFoundation
@testable import StepBack
import UIKit
import XCTest

/// Small generated movies whose pixels say what time it is, so alignment,
/// blending and mirroring can be read back out of an export.
enum GhostTestMovie {

    static let frameRate: Int32 = 30

    /// Grey level (0–1) per half of the *upright* frame at a given time.
    typealias Shade = (_ seconds: Double) -> (left: CGFloat, right: CGFloat)

    /// Writes raw frames of `rawSize`, turned upright by `clockwiseDegrees`,
    /// with a 440 Hz tone when `hasAudio`.
    static func write(
        to url: URL,
        rawSize: CGSize = CGSize(width: 160, height: 90),
        clockwiseDegrees: CGFloat = 0,
        seconds: Double,
        hasAudio: Bool = false,
        shade: Shade
    ) async throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let video = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: Int(rawSize.width),
            AVVideoHeightKey: Int(rawSize.height)
        ])
        let transform = GhostGeometry.uprightTransform(size: rawSize, clockwiseDegrees: clockwiseDegrees)
        video.transform = transform
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: video, sourcePixelBufferAttributes: nil)
        writer.add(video)
        XCTAssertTrue(writer.startWriting())
        writer.startSession(atSourceTime: .zero)

        for index in 0..<Int(seconds * Double(frameRate)) {
            while !video.isReadyForMoreMediaData {
                // Not ready forever once the writer has failed.
                if writer.status != .writing { throw writer.error ?? CocoaError(.fileWriteUnknown) }
                try await Task.sleep(for: .milliseconds(2))
            }
            let time = CMTime(value: CMTimeValue(index), timescale: frameRate)
            let buffer = try frame(rawSize: rawSize, transform: transform, shade: shade(time.seconds))
            adaptor.append(buffer, withPresentationTime: time)
        }
        video.markAsFinished()
        await writer.finishWriting()
        XCTAssertEqual(writer.status, .completed, "\(String(describing: writer.error))")
        if hasAudio { try await addTone(to: url, seconds: seconds) }
    }

    static func frame(
        rawSize: CGSize,
        transform: CGAffineTransform,
        shade: (left: CGFloat, right: CGFloat)
    ) throws -> CVPixelBuffer {
        var created: CVPixelBuffer?
        CVPixelBufferCreate(
            nil, Int(rawSize.width), Int(rawSize.height), kCVPixelFormatType_32BGRA,
            [kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary] as CFDictionary, &created
        )
        let buffer = try XCTUnwrap(created)
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        let context = try XCTUnwrap(CGContext(
            data: CVPixelBufferGetBaseAddress(buffer),
            width: Int(rawSize.width), height: Int(rawSize.height),
            bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ))
        context.translateBy(x: 0, y: rawSize.height)
        context.scaleBy(x: 1, y: -1)
        context.concatenate(transform.inverted())
        let upright = CGRect(origin: .zero, size: rawSize).applying(transform)
        let halves = upright.divided(atDistance: upright.width / 2, from: .minXEdge)
        context.setFillColor(red: shade.left, green: shade.left, blue: shade.left, alpha: 1)
        context.fill(halves.slice)
        context.setFillColor(red: shade.right, green: shade.right, blue: shade.right, alpha: 1)
        context.fill(halves.remainder)
        return buffer
    }

    private static func addTone(to url: URL, seconds: Double) async throws {
        let toneURL = url.deletingPathExtension().appendingPathExtension("wav")
        let silentURL = url.deletingPathExtension().appendingPathExtension("silent.mov")
        defer {
            try? FileManager.default.removeItem(at: toneURL)
            try? FileManager.default.removeItem(at: silentURL)
        }
        try writeTone(to: toneURL, seconds: seconds)
        try FileManager.default.moveItem(at: url, to: silentURL)
        let composition = AVMutableComposition()
        for source in [silentURL, toneURL] {
            let asset = AVURLAsset(url: source)
            let duration = try await asset.load(.duration)
            try await composition.insertTimeRange(
                CMTimeRange(start: .zero, duration: duration), of: asset, at: .zero
            )
        }
        let session = try XCTUnwrap(AVAssetExportSession(
            asset: composition, presetName: AVAssetExportPresetPassthrough
        ))
        session.outputURL = url
        session.outputFileType = .mov
        await session.export()
        XCTAssertEqual(session.status, .completed, "\(String(describing: session.error))")
    }

    private static func writeTone(to url: URL, seconds: Double) throws {
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1))
        let frames = AVAudioFrameCount(seconds * 44_100)
        let pcm = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames))
        pcm.frameLength = frames
        let samples = try XCTUnwrap(pcm.floatChannelData)[0]
        for index in 0..<Int(frames) { samples[index] = sin(Float(index) * 2 * .pi * 440 / 44_100) * 0.5 }
        // Scoped so the file is closed, and its header written, on return.
        let file = try AVAudioFile(forWriting: url, settings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 44_100,
            AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 16
        ])
        try file.write(from: pcm)
    }

    /// Red channel (0–1) at a fractional position of the upright frame.
    static func level(in asset: AVAsset, at seconds: Double, point: CGPoint) async throws -> Double {
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        let image = try await generator.image(at: CMTime(seconds: seconds, preferredTimescale: 600)).image
        return try level(in: image, point: point)
    }

    static func level(in image: CGImage, point: CGPoint) throws -> Double {
        var pixel = [UInt8](repeating: 0, count: 4)
        let context = try XCTUnwrap(CGContext(
            data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
            space: image.colorSpace ?? CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.interpolationQuality = .none
        let size = CGSize(width: image.width, height: image.height)
        context.draw(image, in: CGRect(
            origin: CGPoint(x: -point.x * size.width, y: -(1 - point.y) * size.height),
            size: size
        ))
        return Double(pixel[0]) / 255
    }
}

func ghostSeconds(_ value: Double) -> CMTime {
    CMTime(seconds: value, preferredTimescale: 60_000)
}

/// A camera whose "recording" is a prepared movie.
@MainActor
final class StubCaptureSource: GhostCaptureSource {
    let previewView = UIView()
    var onEvent: ((GhostCaptureEvent) -> Void)?
    var prepareError: Error?
    var stopError: Error?
    /// Copied to wherever the session asks for the camera file.
    var movie: URL?
    /// First frame relative to when recording was asked to start.
    var firstFrameDelay = 0.0
    var duration = 2.0
    private(set) var isLive = false
    private(set) var wasCancelled = false
    private(set) var recordingURL: URL?
    private var startedAt = CMTime.zero

    func prepare() async throws {
        if let prepareError { throw prepareError }
        isLive = true
    }

    func startRecording(to url: URL) throws {
        recordingURL = url
        startedAt = CMClockGetTime(CMClockGetHostTimeClock())
        if let movie { try FileManager.default.copyItem(at: movie, to: url) }
    }

    func stopRecording() async throws -> GhostCapture {
        if let stopError { throw stopError }
        return GhostCapture(
            url: try XCTUnwrap(recordingURL),
            firstFrame: startedAt + ghostSeconds(firstFrameDelay),
            duration: ghostSeconds(duration)
        )
    }

    func cancelRecording() async { wasCancelled = true }
    func suspend() { isLive = false }
}

@MainActor
final class StubReferencePlayer: GhostReferencePlaying {
    let player = AVPlayer()
    var isPlaying = false
    var hasReachedEnd = false
    /// Extra delay between the asked-for and the actual start.
    var startDelay = 0.0
    private var range = CMTimeRange.zero
    private var start: CMTime?

    var anchor: GhostReferenceAnchor? {
        guard isPlaying, let start else { return nil }
        return GhostReferenceAnchor(item: range.start, host: start + ghostSeconds(startDelay))
    }

    func prepare(range: CMTimeRange) async throws { self.range = range }

    func start(atHostTime hostTime: CMTime) {
        start = hostTime
        isPlaying = true
    }

    func stop() { isPlaying = false }
}

final class StubSaver: GhostVideoSaving, @unchecked Sendable {
    var allowsAccess = true
    var error: Error?
    private(set) var savedDuration: Double?
    private(set) var savedHasAudio: Bool?

    func requestAccess() async -> Bool { allowsAccess }

    func save(videoAt url: URL) async throws {
        if let error { throw error }
        let asset = AVURLAsset(url: url)
        savedDuration = try await asset.load(.duration).seconds
        savedHasAudio = try await !asset.loadTracks(withMediaType: .audio).isEmpty
    }
}
