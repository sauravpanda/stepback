import AVFoundation
@testable import StepBack
import XCTest

/// Exports real (tiny) movies and reads the result back.
final class GhostCompositeTests: XCTestCase {

    private var folder = URL(fileURLWithPath: "/")
    private let centreLeft = CGPoint(x: 0.4, y: 0.5)
    private let centreRight = CGPoint(x: 0.6, y: 0.5)

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: folder)
    }

    private func movie(
        _ name: String,
        rawSize: CGSize = CGSize(width: 160, height: 90),
        clockwiseDegrees: CGFloat = 0,
        seconds: Double = 2,
        hasAudio: Bool = false,
        shade: GhostTestMovie.Shade
    ) async throws -> AVURLAsset {
        let url = folder.appendingPathComponent(name)
        try await GhostTestMovie.write(
            to: url, rawSize: rawSize, clockwiseDegrees: clockwiseDegrees,
            seconds: seconds, hasAudio: hasAudio, shade: shade
        )
        return AVURLAsset(url: url)
    }

    private func alignment(captureLead: Double = 0, duration: Double = 2) throws -> GhostAlignment {
        try XCTUnwrap(GhostAlignment(
            anchor: GhostReferenceAnchor(item: .zero, host: ghostSeconds(100)),
            referenceRange: CMTimeRange(start: .zero, duration: ghostSeconds(duration)),
            captureFirstFrame: ghostSeconds(100 - captureLead),
            captureDuration: ghostSeconds(duration + captureLead)
        ))
    }

    private func export(
        reference: AVAsset,
        capture: AVAsset,
        alignment: GhostAlignment,
        quarterTurns: Int = 0,
        settings: GhostSettings
    ) async throws -> AVURLAsset {
        let composite = try await GhostComposite.build(
            reference: reference, quarterTurns: quarterTurns, capture: capture,
            alignment: alignment, audio: settings.audio
        )
        let url = folder.appendingPathComponent("export-\(UUID().uuidString).mov")
        try await GhostExporter.export(composite, settings: settings, to: url) { _ in }
        return AVURLAsset(url: url)
    }

    func test_opacity_weightsTheTwoPictures() async throws {
        let reference = try await movie("reference.mov") { _ in (0.2, 0.2) }
        let capture = try await movie("camera.mov") { _ in (0.8, 0.8) }
        // Plain playback of each source, so codec and colour handling cancel out.
        let low = try await GhostTestMovie.level(in: reference, at: 1, point: centreLeft)
        let high = try await GhostTestMovie.level(in: capture, at: 1, point: centreLeft)
        for opacity in [0.3, 0.7] {
            var settings = GhostSettings()
            settings.setOpacity(opacity)
            let result = try await export(
                reference: reference, capture: capture, alignment: alignment(), settings: settings
            )
            let level = try await GhostTestMovie.level(in: result, at: 1, point: centreLeft)
            XCTAssertEqual(level, low + (high - low) * opacity, accuracy: 0.05, "opacity \(opacity)")
        }
    }

    /// Both movies turn white at the same moment on the host clock; the
    /// camera had been running 0.5 s longer. In the export they must switch
    /// on the same frame, with no half-lit stretch in between.
    func test_offset_linesTheTwoRecordingsUp() async throws {
        let reference = try await movie("reference.mov") { $0 < 0.999 ? (0, 0) : (1, 1) }
        let capture = try await movie("camera.mov", seconds: 2.5) { $0 < 1.499 ? (0, 0) : (1, 1) }
        let result = try await export(
            reference: reference, capture: capture,
            alignment: alignment(captureLead: 0.5), settings: GhostSettings()
        )
        let before = try await GhostTestMovie.level(in: result, at: 1 - 1.5 / 30, point: centreLeft)
        let after = try await GhostTestMovie.level(in: result, at: 1 + 1.5 / 30, point: centreLeft)
        XCTAssertLessThan(before, 0.1)
        XCTAssertGreaterThan(after, 0.9)
    }

    func test_sidewaysCamera_comesOutUprightAndMirrored() async throws {
        let reference = try await movie("reference.mov", rawSize: CGSize(width: 90, height: 160)) { _ in (0, 0) }
        let capture = try await movie("camera.mov", clockwiseDegrees: 90) { _ in (1, 0) }
        for mirrored in [false, true] {
            var settings = GhostSettings()
            settings.mirrored = mirrored
            let result = try await export(
                reference: reference, capture: capture, alignment: alignment(), settings: settings
            )
            let left = try await GhostTestMovie.level(in: result, at: 1, point: CGPoint(x: 0.25, y: 0.5))
            let right = try await GhostTestMovie.level(in: result, at: 1, point: CGPoint(x: 0.75, y: 0.5))
            XCTAssertGreaterThan(mirrored ? right : left, 0.35)
            XCTAssertLessThan(mirrored ? left : right, 0.1)
        }
    }

    func test_rotatedReference_exportsAsShown() async throws {
        let reference = try await movie("reference.mov") { _ in (1, 0) }
        let capture = try await movie("camera.mov") { _ in (0, 0) }
        let result = try await export(
            reference: reference, capture: capture, alignment: alignment(), quarterTurns: 1,
            settings: GhostSettings()
        )
        let track = try await result.loadTracks(withMediaType: .video).first
        let size = try await XCTUnwrap(track).load(.naturalSize)
        XCTAssertEqual(size, CGSize(width: 90, height: 160))
        // Clockwise: what was on the left is now on top.
        let top = try await GhostTestMovie.level(in: result, at: 1, point: CGPoint(x: 0.5, y: 0.1))
        let bottom = try await GhostTestMovie.level(in: result, at: 1, point: CGPoint(x: 0.5, y: 0.9))
        XCTAssertGreaterThan(top, 0.9)
        XCTAssertLessThan(bottom, 0.1)
    }

    func test_audio_isTheReferencesUnlessSilenced() async throws {
        let reference = try await movie("reference.mov", hasAudio: true) { _ in (0, 0) }
        let capture = try await movie("camera.mov") { _ in (1, 1) }
        let withSound = try await export(
            reference: reference, capture: capture, alignment: alignment(), settings: GhostSettings()
        )
        let audioTracks = try await withSound.loadTracks(withMediaType: .audio)
        XCTAssertEqual(audioTracks.count, 1)
        let peak = try await peakSample(in: withSound)
        XCTAssertGreaterThan(peak, 0.3)

        var silent = GhostSettings()
        silent.audio = .silent
        let withoutSound = try await export(
            reference: reference, capture: capture, alignment: alignment(), settings: silent
        )
        let silentTracks = try await withoutSound.loadTracks(withMediaType: .audio)
        XCTAssertTrue(silentTracks.isEmpty)
    }

    func test_referenceWithoutSound_stillExports() async throws {
        let reference = try await movie("reference.mov") { _ in (0, 0) }
        let capture = try await movie("camera.mov") { _ in (1, 1) }
        let result = try await export(
            reference: reference, capture: capture, alignment: alignment(), settings: GhostSettings()
        )
        let duration = try await result.load(.duration).seconds
        XCTAssertEqual(duration, 2, accuracy: 0.05)
    }

    /// The review screen plays the same composition instead of exporting it.
    @MainActor
    func test_preview_drawsBlendedFramesDuringPlayback() async throws {
        let reference = try await movie("reference.mov", hasAudio: true) { _ in (0, 0) }
        let capture = try await movie("camera.mov") { _ in (1, 1) }
        let composite = try await GhostComposite.build(
            reference: reference, quarterTurns: 0, capture: capture, alignment: alignment(), audio: .reference
        )
        let item = AVPlayerItem(asset: composite.composition)
        item.videoComposition = composite.videoComposition(settings: GhostSettings())
        let output = AVPlayerItemVideoOutput(pixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
        ])
        item.add(output)
        let player = AVPlayer(playerItem: item)
        defer { player.replaceCurrentItem(with: nil) }
        player.play()
        var frame: CVPixelBuffer?
        for _ in 0..<500 where frame == nil {
            try await Task.sleep(for: .milliseconds(20))
            frame = output.copyPixelBuffer(forItemTime: item.currentTime(), itemTimeForDisplay: nil)
        }
        let detail = "status \(item.status.rawValue), \(String(describing: item.error)), "
            + "at \(item.currentTime().seconds), \(player.timeControlStatus.rawValue)"
        let image = CIImage(cvPixelBuffer: try XCTUnwrap(frame, detail))
        let drawn = try XCTUnwrap(CIContext().createCGImage(image, from: image.extent))
        XCTAssertEqual(try GhostTestMovie.level(in: drawn, point: centreLeft), 0.5, accuracy: 0.1)
    }

    func test_cancelledExport_leavesNoFile() async throws {
        let reference = try await movie("reference.mov") { _ in (0, 0) }
        let capture = try await movie("camera.mov") { _ in (1, 1) }
        let composite = try await GhostComposite.build(
            reference: reference, quarterTurns: 0, capture: capture, alignment: alignment(), audio: .reference
        )
        let url = folder.appendingPathComponent("cancelled.mov")
        // Both before the export has begun and on its first progress report.
        for cancelsImmediately in [true, false] {
            let (reports, report) = AsyncStream.makeStream(of: Void.self)
            let task = Task {
                try await GhostExporter.export(composite, settings: GhostSettings(), to: url) { _ in report.yield() }
            }
            if !cancelsImmediately { for await _ in reports { break } }
            task.cancel()
            do {
                try await task.value
                XCTFail("Expected a cancellation")
            } catch {
                XCTAssertTrue(error is CancellationError, "\(error)")
            }
            XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        }
    }

    func test_frameDuration_staysSane() {
        XCTAssertEqual(GhostComposite.frameDuration(nominalFrameRate: 240).seconds, 1.0 / 60, accuracy: 0.0001)
        XCTAssertEqual(GhostComposite.frameDuration(nominalFrameRate: 29.97).seconds, 1 / 29.97, accuracy: 0.0001)
        XCTAssertEqual(GhostComposite.frameDuration(nominalFrameRate: 0).seconds, 1.0 / 30, accuracy: 0.0001)
    }

    func test_writer_reportsFirstFrameTimeAndOrientation() async throws {
        let url = folder.appendingPathComponent("take.mov")
        let writer = try GhostTakeWriter(url: url, clockwiseDegrees: 90)
        let size = CGSize(width: 320, height: 180)
        for index in 0..<30 {
            let buffer = try GhostTestMovie.frame(rawSize: size, transform: .identity, shade: (1, 0))
            writer.append(buffer, hostTime: ghostSeconds(1_234.5 + Double(index) / 30))
            try await Task.sleep(for: .milliseconds(5))
        }
        let capture = try await writer.finish()
        XCTAssertEqual(capture.firstFrame.seconds, 1_234.5, accuracy: 0.0001)
        XCTAssertEqual(capture.duration.seconds, 1, accuracy: 0.05)
        let track = try await AVURLAsset(url: url).loadTracks(withMediaType: .video).first
        let (transform, range) = try await XCTUnwrap(track).load(.preferredTransform, .timeRange)
        XCTAssertEqual(transform, GhostGeometry.uprightTransform(size: size, clockwiseDegrees: 90))
        XCTAssertEqual(range.start.seconds, 0, accuracy: 0.001)
    }

    func test_writerWithoutFrames_failsAndCleansUp() async throws {
        let url = folder.appendingPathComponent("empty.mov")
        let writer = try GhostTakeWriter(url: url, clockwiseDegrees: 90)
        do {
            _ = try await writer.finish()
            XCTFail("Expected a failure")
        } catch {
            guard case GhostFailure.captureFailed = error else { return XCTFail("\(error)") }
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    private func peakSample(in asset: AVAsset) async throws -> Float {
        let track = try await unwrapped(asset.loadTracks(withMediaType: .audio).first)
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true, AVLinearPCMIsNonInterleaved: false
        ])
        reader.add(output)
        reader.startReading()
        var peak: Float = 0
        while let sample = output.copyNextSampleBuffer() {
            guard let block = CMSampleBufferGetDataBuffer(sample) else { continue }
            var values = [Float](repeating: 0, count: CMBlockBufferGetDataLength(block) / 4)
            CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: values.count * 4, destination: &values)
            peak = max(peak, values.map(abs).max() ?? 0)
        }
        return peak
    }

    private func unwrapped<Value>(_ value: Value?) throws -> Value { try XCTUnwrap(value) }
}
