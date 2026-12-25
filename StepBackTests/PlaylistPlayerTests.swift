import AVFoundation
import Combine
@testable import StepBack
import XCTest

/// Drives the real `AVPlayer` over short generated videos.
@MainActor
final class PlaylistPlayerTests: XCTestCase {

    private var videoURL: URL!

    override func setUp() async throws {
        videoURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("playlist-\(UUID().uuidString).mov")
        try await Self.writeVideo(to: videoURL, seconds: 3)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: videoURL)
    }

    private func step(_ title: String, _ start: Double, _ end: Double, url: URL? = nil) -> PlaylistStep {
        PlaylistStep(
            id: UUID(), title: title, clipID: UUID(), clipTitle: "Clip",
            startSeconds: start, endSeconds: end, speed: 1,
            assetIdentifier: "", cloudAssetIdentifier: nil, localFileURL: url ?? videoURL
        )
    }

    private func wait(
        _ what: String, for condition: @escaping @MainActor () -> Bool,
        file: StaticString = #filePath, line: UInt = #line
    ) async throws {
        let deadline = Date().addingTimeInterval(30)
        while !condition() {
            guard Date() < deadline else { return XCTFail("Timed out: \(what)", file: file, line: line) }
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    func testPlaysThroughEveryStepAndStops() async throws {
        let player = PlaylistPlayer()
        let steps = [step("One", 0.5, 1), step("Two", 2, 2.4), step("Three", 1, 1.4)]
        player.update(steps: steps)
        var visited: [UUID] = []
        let subscription = player.$queue.compactMap(\.currentID).removeDuplicates().sink { visited.append($0) }
        defer { subscription.cancel() }

        player.play()
        XCTAssertTrue(player.isPlaying)
        try await wait("the routine to finish") { !player.isPlaying }

        XCTAssertEqual(visited, steps.map(\.id))
        XCTAssertNil(player.queue.currentID)
        XCTAssertTrue(player.queue.unplayableIDs.isEmpty)
        XCTAssertNil(player.player.currentItem)
    }

    func testStartsAtThePatternAndNotTheVideo() async throws {
        let player = PlaylistPlayer()
        let late = step("Late", 2, 2.9)
        player.update(steps: [late])
        player.play(late.id)
        try await wait("playback") { player.player.rate > 0 && player.player.currentTime().seconds > 2.05 }
        XCTAssertLessThan(player.player.currentTime().seconds, 3)
        XCTAssertGreaterThan(player.progress, 0)
        player.pause()
    }

    func testSkipsAVideoThatIsMissingOrTooShort() async throws {
        let player = PlaylistPlayer()
        let missing = step("Missing", 0, 1, url: videoURL.appendingPathExtension("gone"))
        let outside = step("Outside", 50, 51)
        let good = step("Good", 0, 0.4)
        player.update(steps: [missing, outside, good])
        player.play()
        try await wait("the routine to finish") { !player.isPlaying }
        XCTAssertEqual(player.queue.unplayableIDs, [missing.id, outside.id])
    }

    func testPausingWhileLoadingDoesNotStartPlayback() async throws {
        let player = PlaylistPlayer()
        player.update(steps: [step("One", 0, 2)])
        player.play()
        player.pause()
        try await wait("the video to load") { !player.isLoading }
        XCTAssertEqual(player.player.rate, 0)
        player.play()
        XCTAssertGreaterThan(player.player.rate, 0)
        player.pause()
    }

    func testRemovingThePlayingStepMovesOn() async throws {
        let player = PlaylistPlayer()
        let steps = [step("One", 0, 3), step("Two", 0, 3)]
        player.update(steps: steps)
        player.play()
        try await wait("playback") { player.player.rate > 0 }
        player.update(steps: [steps[1]])
        XCTAssertEqual(player.queue.currentID, steps[1].id)
        try await wait("the next step") { player.player.rate > 0 }
        player.update(steps: [])
        XCTAssertFalse(player.isPlaying)
        XCTAssertNil(player.player.currentItem)
    }

    func testPausingThenRemovingTheStepStaysPaused() async throws {
        let player = PlaylistPlayer()
        let steps = [step("One", 0, 3), step("Two", 0, 3)]
        player.update(steps: steps)
        player.play()
        try await wait("playback") { player.player.rate > 0 }
        player.pause()
        player.update(steps: [steps[1]])
        XCTAssertFalse(player.isPlaying)
        XCTAssertEqual(player.queue.currentID, steps[1].id)
        player.play()
        try await wait("the next step") { player.player.rate > 0 }
        player.pause()
    }

    // MARK: - Fixture

    private static func writeVideo(to url: URL, seconds: Int) async throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 64, AVVideoHeightKey: 64
        ])
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: nil)
        writer.add(input)
        writer.startWriting()
        writer.startSession(atSourceTime: .zero)
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(nil, 64, 64, kCVPixelFormatType_32BGRA, nil, &buffer)
        let pixels = try XCTUnwrap(buffer)
        for frame in 0..<(seconds * 10) {
            while !input.isReadyForMoreMediaData {
                try await Task.sleep(for: .milliseconds(5))
            }
            adaptor.append(pixels, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: 10))
        }
        input.markAsFinished()
        writer.endSession(atSourceTime: CMTime(value: CMTimeValue(seconds), timescale: 1))
        await writer.finishWriting()
        XCTAssertEqual(writer.status, .completed)
    }
}
