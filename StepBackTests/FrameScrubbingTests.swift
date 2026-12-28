import AVFoundation
@testable import StepBack
import SwiftUI
import XCTest

/// Scrubbing against a real player and a generated 24 fps clip.
@MainActor
final class FrameScrubbingTests: XCTestCase {

    private var url = URL(fileURLWithPath: "/dev/null")

    override func setUp() async throws {
        url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).mp4")
        try await writeClip(to: url, framesPerSecond: 24, frameCount: 72)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: url)
    }

    func testRapidScrubsLandOnTheLastTarget() async throws {
        let viewModel = try await loadedViewModel()
        XCTAssertEqual(viewModel.frameRate, 24, accuracy: 0.1)
        let timeline = FrameTimeline(duration: viewModel.duration, frameRate: viewModel.frameRate)
        var target = 0.0
        for index in 1...50 {
            target = timeline.snap(Double(index) / 24)
            viewModel.scrub(to: target)
            XCTAssertEqual(viewModel.currentTime, target)
        }
        try await waitForPlayer(viewModel, at: target)
    }

    func testScrubPausesPlayback() async throws {
        let viewModel = try await loadedViewModel()
        viewModel.play()
        viewModel.scrub(to: 1)
        XCTAssertFalse(viewModel.isPlaying)
        XCTAssertEqual(viewModel.player.rate, 0)
    }

    func testScrubbingPastTheLoopEndStaysPutSoBCanMoveLater() async throws {
        let viewModel = try await loadedViewModel()
        viewModel.setLoop(start: 0.5, end: 1)
        viewModel.scrub(to: 2)
        try await waitForPlayer(viewModel, at: 2)
        XCTAssertEqual(viewModel.currentTime, 2, accuracy: 0.002)
        viewModel.markLoopEnd()
        XCTAssertEqual(viewModel.loopEnd ?? 0, 2, accuracy: 0.002)
    }

    func testSpeedControlsFitANarrowPhone() {
        // A 375pt phone, less the sheet's form insets.
        for speed in SpeedPills.speeds + [0.1, 2] {
            let pills = UIHostingController(rootView: SpeedPills(selected: speed, onSelect: { _ in }))
            XCTAssertLessThanOrEqual(pills.sizeThatFits(in: CGSize(width: 303, height: 400)).width, 303)
            let button = UIHostingController(rootView: SpeedMenuButton(selected: speed, onSelect: { _ in }))
            // What a 347pt transport row leaves beside A, B, clear and play.
            XCTAssertLessThanOrEqual(button.sizeThatFits(in: CGSize(width: 400, height: 60)).width, 77)
        }
    }

    // MARK: - Helpers

    private func loadedViewModel() async throws -> PracticePlayerViewModel {
        let viewModel = PracticePlayerViewModel(assetIdentifier: "test", localFileURL: url)
        await viewModel.load()
        XCTAssertNil(viewModel.loadError)
        XCTAssertTrue(viewModel.isReady)
        let deadline = Date().addingTimeInterval(10)
        while viewModel.player.currentItem?.status != .readyToPlay, Date() < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertEqual(viewModel.player.currentItem?.status, .readyToPlay)
        return viewModel
    }

    /// Waits for the picture to arrive, then a little longer to catch
    /// anything that would move it again.
    private func waitForPlayer(_ viewModel: PracticePlayerViewModel, at time: Double) async throws {
        let deadline = Date().addingTimeInterval(10)
        while abs(viewModel.player.currentTime().seconds - time) > 0.002, Date() < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(viewModel.player.currentTime().seconds, time, accuracy: 0.002)
    }

    private func writeClip(to url: URL, framesPerSecond: Int32, frameCount: Int64) async throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: 64,
            AVVideoHeightKey: 64
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: nil)
        writer.add(input)
        XCTAssertTrue(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(nil, 64, 64, kCVPixelFormatType_32BGRA, nil, &buffer)
        let pixels = try XCTUnwrap(buffer)
        for frame in 0..<frameCount {
            while !input.isReadyForMoreMediaData {
                try await Task.sleep(for: .milliseconds(5))
            }
            adaptor.append(pixels, withPresentationTime: CMTime(value: frame, timescale: framesPerSecond))
        }
        input.markAsFinished()
        await writer.finishWriting()
        XCTAssertEqual(writer.status, .completed)
    }
}
