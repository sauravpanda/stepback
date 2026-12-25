import AVFoundation
@testable import StepBack
import XCTest

/// The whole flow with a stub camera and player but real files, blending
/// and export.
@MainActor
final class GhostRecordingSessionTests: XCTestCase {

    private var folder = URL(fileURLWithPath: "/")
    private var root: URL { folder.appendingPathComponent("takes") }
    private var source = StubCaptureSource()
    private var player = StubReferencePlayer()
    private var saver = StubSaver()
    private var freeBytes: Int64? = 10_000_000_000
    private var audioRestores = 0

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        source = StubCaptureSource()
        player = StubReferencePlayer()
        saver = StubSaver()
        freeBytes = 10_000_000_000
        audioRestores = 0
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: folder)
    }

    /// Encoded once and shared: the session only ever reads or copies them.
    private static var cachedMovies: (reference: URL, camera: URL)?

    private static func movies() async throws -> (reference: URL, camera: URL) {
        if let cachedMovies { return cachedMovies }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let reference = directory.appendingPathComponent("reference.mov")
        let camera = directory.appendingPathComponent("camera.mov")
        try await GhostTestMovie.write(to: reference, seconds: 2, hasAudio: true) { _ in (0, 0) }
        try await GhostTestMovie.write(to: camera, seconds: 2) { _ in (1, 1) }
        cachedMovies = (reference, camera)
        return (reference, camera)
    }

    override static func tearDown() {
        MainActor.assumeIsolated {
            if let folder = cachedMovies?.reference.deletingLastPathComponent() {
                try? FileManager.default.removeItem(at: folder)
            }
            cachedMovies = nil
        }
    }

    private func makeSession() async throws -> GhostRecordingSession {
        let (reference, camera) = try await Self.movies()
        source.movie = camera
        let session = GhostRecordingSession(
            reference: GhostReference(
                asset: AVURLAsset(url: reference),
                range: CMTimeRange(start: .zero, duration: ghostSeconds(2)),
                quarterTurns: 0
            ),
            source: source,
            referencePlayer: player,
            storage: GhostStorage(root: root) { [weak self] in self?.freeBytes },
            saver: saver,
            timing: .init(lead: 0.1, tick: .milliseconds(10)),
            restoreAudio: { [weak self] in self?.audioRestores += 1 }
        )
        session.countdownSeconds = 0
        return session
    }

    private func wait(
        for session: GhostRecordingSession,
        _ description: String,
        file: StaticString = #filePath,
        line: UInt = #line,
        until condition: (GhostRecordingSession.Phase) -> Bool
    ) async throws {
        // Generous, because an export on a busy machine can take a minute.
        let deadline = ContinuousClock.now + .seconds(120)
        while ContinuousClock.now < deadline {
            if condition(session.phase) { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("Timed out waiting for \(description); phase is \(session.phase)", file: file, line: line)
    }

    /// Records until the clip runs out and lands on the review screen.
    private func recordToReview(_ session: GhostRecordingSession) async throws {
        await session.open()
        session.startRecording()
        try await wait(for: session, "recording") { $0 == .recording }
        player.hasReachedEnd = true
        try await wait(for: session, "review") { $0 == .review }
    }

    private var leftoverFiles: [String] {
        (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []
    }

    // MARK: - Happy path

    func test_recordReviewSave() async throws {
        let session = try await makeSession()
        try await recordToReview(session)
        XCTAssertNil(session.notice)
        XCTAssertNotNil(session.previewPlayer.currentItem?.videoComposition)
        XCTAssertFalse(source.isLive, "The camera should be off while reviewing")
        XCTAssertNil(saver.savedDuration, "Nothing may reach Photos before Save")

        session.save()
        try await wait(for: session, "saved") { $0 == .saved }
        XCTAssertEqual(try XCTUnwrap(saver.savedDuration), 2, accuracy: 0.15)
        XCTAssertEqual(saver.savedHasAudio, true)

        await session.close()
        XCTAssertEqual(leftoverFiles, [])
        XCTAssertEqual(audioRestores, 1)
        XCTAssertFalse(player.isPlaying)
    }

    func test_alignment_usesWhenPlaybackReallyStarted() async throws {
        let session = try await makeSession()
        player.startDelay = 0.3
        source.firstFrameDelay = 0.05
        try await recordToReview(session)
        // The camera's first frame came 0.25 s before the clip got going,
        // give or take the moment between the two start calls.
        let alignment = try XCTUnwrap(session.alignment)
        XCTAssertEqual(alignment.captureStart.seconds, 0.25, accuracy: 0.05)
        XCTAssertEqual(alignment.referenceStart.seconds, 0, accuracy: 0.001)
    }

    /// Whether the blend can be *played* depends on the system (the iOS 27.0
    /// simulator can't), so accept either, but never a silent black screen.
    func test_review_playsTheBlendOrShowsAStill() async throws {
        let session = try await makeSession()
        try await recordToReview(session)
        let item = try XCTUnwrap(session.previewPlayer.currentItem)
        for _ in 0..<2_000 where item.status != .readyToPlay && session.previewStill == nil {
            try await Task.sleep(for: .milliseconds(10))
        }
        if item.status == .readyToPlay { return XCTAssertNil(session.previewStill) }
        // Black clip, white camera: the still is as bright as the opacity.
        let centre = CGPoint(x: 0.4, y: 0.5)
        let first = try XCTUnwrap(session.previewStill)
        XCTAssertEqual(try GhostTestMovie.level(in: XCTUnwrap(first.cgImage), point: centre), 0.5, accuracy: 0.1)
        session.update { $0.setOpacity(0.7) }
        for _ in 0..<2_000 where session.previewStill === first { try await Task.sleep(for: .milliseconds(10)) }
        let second = try XCTUnwrap(session.previewStill?.cgImage)
        XCTAssertEqual(try GhostTestMovie.level(in: second, point: centre), 0.7, accuracy: 0.1)
    }

    func test_silentExport_hasNoAudioTrack() async throws {
        let session = try await makeSession()
        try await recordToReview(session)
        session.update { $0.audio = .silent }
        XCTAssertTrue(session.previewPlayer.isMuted)
        session.save()
        try await wait(for: session, "saved") { $0 == .saved }
        XCTAssertEqual(saver.savedHasAudio, false)
        session.update { $0.setOpacity(0.3) }
        XCTAssertEqual(session.phase, .review, "A changed blend can be saved again")
        await session.close()
    }

    func test_retake_deletesTheOldTakeAndRestartsTheCamera() async throws {
        let session = try await makeSession()
        try await recordToReview(session)
        XCTAssertEqual(leftoverFiles.count, 1)
        await session.retake()
        XCTAssertEqual(session.phase, .ready)
        XCTAssertTrue(source.isLive)
        XCTAssertEqual(leftoverFiles, [])
        XCTAssertNil(session.previewPlayer.currentItem)
    }

    // MARK: - Before recording

    func test_cameraProblems_areExplained() async throws {
        for failure in [GhostFailure.cameraDenied, .cameraRestricted, .noCamera] {
            source = StubCaptureSource()
            source.prepareError = failure
            let session = try await makeSession()
            await session.open()
            XCTAssertEqual(session.phase, .unavailable(failure))
            session.startRecording()
            XCTAssertEqual(session.phase, .unavailable(failure))
            source.prepareError = nil
            await session.prepare()
            XCTAssertEqual(session.phase, .ready)
        }
        XCTAssertTrue(GhostFailure.cameraDenied.isFixedInSettings)
        XCTAssertFalse(GhostFailure.noCamera.isFixedInSettings)
    }

    func test_lowSpace_refusesToStart() async throws {
        let session = try await makeSession()
        await session.open()
        freeBytes = GhostStorage.reserveBytes
        session.startRecording()
        XCTAssertEqual(session.phase, .ready)
        XCTAssertEqual(session.notice?.text, GhostFailure.notEnoughSpace.localizedDescription)
        XCTAssertEqual(leftoverFiles, [])
    }

    func test_unknownFreeSpace_isNotTreatedAsFull() {
        XCTAssertTrue(GhostStorage(root: root) { nil }.hasRoom(forSeconds: 600))
    }

    func test_opening_sweepsLeftoversFromACrash() async throws {
        _ = try GhostStorage(root: root).makeTake()
        XCTAssertEqual(leftoverFiles.count, 1)
        let session = try await makeSession()
        await session.open()
        XCTAssertEqual(leftoverFiles, [])
    }

    func test_cancelDuringCountdown_leavesNothing() async throws {
        let session = try await makeSession()
        await session.open()
        session.countdownSeconds = 5
        session.startRecording()
        XCTAssertEqual(session.phase, .countdown(5))
        session.stop()
        try await wait(for: session, "ready") { $0 == .ready }
        XCTAssertNil(session.notice)
        XCTAssertNil(source.recordingURL)
        XCTAssertEqual(leftoverFiles, [])
    }
}

// MARK: - During recording

extension GhostRecordingSessionTests {

    func test_interruption_keepsWhatWasRecorded() async throws {
        let session = try await makeSession()
        await session.open()
        session.startRecording()
        try await wait(for: session, "recording") { $0 == .recording }
        try await Task.sleep(for: .milliseconds(50))
        source.onEvent?(.interrupted)
        try await wait(for: session, "review") { $0 == .review }
        XCTAssertNotNil(session.notice)
        XCTAssertTrue(session.isCameraInterrupted)
        source.onEvent?(.resumed)
        XCTAssertFalse(session.isCameraInterrupted)
    }

    func test_backgrounding_stopsTheTake() async throws {
        let session = try await makeSession()
        await session.open()
        session.startRecording()
        try await wait(for: session, "recording") { $0 == .recording }
        try await Task.sleep(for: .milliseconds(50))
        session.enterBackground()
        try await wait(for: session, "review") { $0 == .review }
        XCTAssertFalse(player.isPlaying)
    }

    func test_clipPausedByTheSystem_endsTheTake() async throws {
        let session = try await makeSession()
        await session.open()
        session.startRecording()
        try await wait(for: session, "recording") { $0 == .recording }
        try await Task.sleep(for: .milliseconds(50))
        player.isPlaying = false
        try await wait(for: session, "review") { $0 == .review }
        XCTAssertNotNil(session.notice)
    }

    func test_tooShort_returnsToReady() async throws {
        let session = try await makeSession()
        source.duration = 0.2
        await session.open()
        session.startRecording()
        try await wait(for: session, "recording") { $0 == .recording }
        session.stop()
        try await wait(for: session, "ready") { $0 == .ready }
        XCTAssertEqual(session.notice?.text, GhostFailure.tooShort.localizedDescription)
        XCTAssertEqual(leftoverFiles, [])
    }

    func test_cameraFileFailure_returnsToReadyAndCleansUp() async throws {
        let session = try await makeSession()
        source.stopError = GhostFailure.captureFailed("Test")
        await session.open()
        session.startRecording()
        try await wait(for: session, "recording") { $0 == .recording }
        session.stop()
        try await wait(for: session, "ready") { $0 == .ready }
        XCTAssertNotNil(session.notice)
        XCTAssertTrue(source.wasCancelled)
        XCTAssertEqual(leftoverFiles, [])
    }

    func test_closingMidTake_stopsEverythingAndDeletesTheFile() async throws {
        let session = try await makeSession()
        await session.open()
        session.startRecording()
        try await wait(for: session, "recording") { $0 == .recording }
        await session.close()
        XCTAssertFalse(player.isPlaying)
        XCTAssertFalse(source.isLive)
        XCTAssertEqual(leftoverFiles, [])
        XCTAssertEqual(audioRestores, 1)
    }
}

// MARK: - Saving

extension GhostRecordingSessionTests {

    func test_photosDenied_keepsTheTakeForAnotherTry() async throws {
        let session = try await makeSession()
        try await recordToReview(session)
        saver.allowsAccess = false
        session.save()
        try await wait(for: session, "notice") { $0 == .review && session.notice != nil }
        XCTAssertEqual(session.notice?.offersSettings, true)
        saver.allowsAccess = true
        session.save()
        try await wait(for: session, "saved") { $0 == .saved }
    }

    func test_saveFailure_deletesOnlyTheExport() async throws {
        let session = try await makeSession()
        try await recordToReview(session)
        saver.error = CocoaError(.fileWriteOutOfSpace)
        session.save()
        try await wait(for: session, "notice") { $0 == .review && session.notice != nil }
        let take = try XCTUnwrap(leftoverFiles.first)
        let files = try FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent(take).path)
        XCTAssertEqual(files, ["camera.mov"])
    }
}
