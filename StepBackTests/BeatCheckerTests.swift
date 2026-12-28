import Photos
@testable import StepBack
import XCTest

/// The queue: order, skipping, stopping and carrying on.
@MainActor
final class BeatCheckerTests: BeatCheckTestCase {

    func testChecksEveryClipOneAtATimeAndSavesEach() async throws {
        let clips = ["a", "b", "c"].map { addClip($0) }
        let checker = makeChecker()
        await checker.start(clips)?.value

        for clip in clips {
            let saved = try XCTUnwrap(stored(clip))
            XCTAssertEqual(saved.beatTimes, Self.found.beatTimes)
            XCTAssertEqual(saved.firstDownbeatSeconds, 2.25)
            XCTAssertEqual(saved.phraseStanding, .sure)
        }
        let mostActive = await script.mostActive
        XCTAssertEqual(mostActive, 1)
        XCTAssertFalse(checker.isRunning)
    }

    func testClipsThatCannotBeCheckedAreSkippedWithAReason() async throws {
        let expected: [String: BeatCheckNote] = [
            "missing": .missing, "icloud": .inCloud, "silent": .noSound, "beatless": .noBeat, "broken": .failed
        ]
        let clips = expected.keys.sorted().map { addClip($0) }
        let good = addClip("good")
        let checker = makeChecker()
        await checker.start(clips + [good])?.value

        for clip in clips {
            XCTAssertEqual(checker.log.note(for: clip), expected[clip.title], clip.title)
            XCTAssertFalse(clip.hasBeatAnalysis, clip.title)
        }
        XCTAssertEqual(good.phraseStanding, .sure)

        // Only the ones that might go differently next time are left to do.
        let summary = BeatCheckSummary(clips: clips + [good], log: checker.log)
        XCTAssertEqual(Set(summary.toCheck.map(\.title)), ["missing", "icloud", "broken"])
        XCTAssertEqual(summary.counts, [.sure: 1, .notChecked: 5])
    }

    func testDownloadsOnlyWhenAllowed() async {
        let clip = addClip("icloud")
        let checker = makeChecker()
        await checker.start([clip])?.value
        XCTAssertEqual(checker.log.note(for: clip), .inCloud)

        await checker.start([clip], options: .init(allowsDownload: true))?.value
        XCTAssertEqual(clip.phraseStanding, .sure)
        XCTAssertNil(checker.log.note(for: clip))
        let allowed = await script.downloadsAllowed
        XCTAssertEqual(allowed, [false, true])
    }

    // MARK: - Stopping and carrying on

    func testCancelKeepsFinishedClipsAndANewCheckCarriesOn() async throws {
        let clips = ["a", "b", "c"].map { addClip($0) }
        await script.hold("b")
        let checker = makeChecker()
        let task = checker.start(clips)
        try await waitUntilHolding()
        XCTAssertEqual(checker.progress?.done, 1)
        XCTAssertEqual(try stored(clips[0])?.phraseStanding, .sure)

        checker.cancel()
        XCTAssertEqual(checker.progress?.isStopping, true)
        XCTAssertNil(checker.start(clips), "A second check must wait for the first to stop")
        await script.release()
        await task?.value

        XCTAssertFalse(checker.isRunning)
        XCTAssertEqual(clips.map(\.phraseStanding), [.sure, .sure, .notChecked])

        await script.hold("")
        let next = makeChecker()
        await next.start(BeatCheckSummary(clips: clips, log: next.log).toCheck)?.value
        XCTAssertEqual(clips[2].phraseStanding, .sure)
        let loaded = await script.loaded
        XCTAssertEqual(loaded, ["a", "b", "c"])
    }

    func testSettledClipsAreNotCheckedAgainAfterARelaunch() async {
        let different = addClip("old", anchor: 1, beatTimes: [1, 2, 3])
        let silent = addClip("silent")
        await makeChecker().start([different, silent])?.value

        let relaunched = BeatCheckSummary(clips: [different, silent], log: BeatCheckLog(url: logURL))
        XCTAssertTrue(relaunched.toCheck.isEmpty)
        XCTAssertEqual(relaunched.noted[.different], [different])
        XCTAssertEqual(relaunched.noted[.noSound], [silent])

        // Editing the clip makes the old note worthless.
        silent.trimmedFileName = "trimmed.mov"
        XCTAssertEqual(BeatCheckSummary(clips: [silent], log: BeatCheckLog(url: logURL)).toCheck, [silent])
    }

    func testAClipCutOffByLeavingTheAppIsTriedAgain() async throws {
        let clip = addClip("interrupted")
        await script.hold("interrupted")
        await script.failOnce("interrupted")
        let checker = makeChecker()
        let task = checker.start([clip])
        try await waitUntilHolding()
        NotificationCenter.default.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
        await script.hold("")
        await script.release()
        await task?.value
        XCTAssertEqual(clip.phraseStanding, .sure)
    }

    // MARK: - Reading Photos' answer

    func testPhotosAnswersAreSortedIntoReasons() {
        func error(_ info: [AnyHashable: Any]) -> Error? {
            guard case .failure(let error) = ClipAudioLoader.result(video: nil, info: info) else { return nil }
            return error
        }
        XCTAssertEqual(error([PHImageResultIsInCloudKey: true]) as? ClipAudioError, .inCloud)
        XCTAssertEqual(
            error([PHImageErrorKey: PHPhotosError(.networkAccessRequired)]) as? ClipAudioError, .inCloud
        )
        XCTAssertEqual(error([:]) as? ClipAudioError, .missing)
        XCTAssertTrue(error([PHImageCancelledKey: true]) is CancellationError)
    }

    func testATrimmedCopyThatIsGoneIsMissingRatherThanReplacedByTheOriginal() async {
        let clip = addClip("trimmed")
        clip.trimmedFileName = "not-there.mov"
        do {
            _ = try await ClipAudioLoader.load(ClipAudioSource(clip: clip), allowsDownload: false)
            XCTFail("Expected a missing video")
        } catch {
            XCTAssertEqual(error as? ClipAudioError, .missing)
        }
    }
}
