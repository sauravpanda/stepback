@testable import StepBack
import SwiftData
import XCTest

/// What a check may and may not do to a grid the clip already has.
@MainActor
final class BeatCheckProtectionTests: BeatCheckTestCase {

    func testAnUntouchedGridOnlyGainsAScore() async {
        let clip = addClip("same", anchor: 2.25, beatTimes: Self.found.beatTimes)
        await makeChecker().start([clip])?.value
        XCTAssertEqual(clip.firstDownbeatSeconds, 2.25)
        XCTAssertEqual(clip.phraseConfidence, 0.9)
    }

    func testAOneSetByHandIsNeverReplaced() async {
        let tapped = addClip("tapped", anchor: 2.31, beatTimes: Self.found.beatTimes)
        let nudged = addClip("nudged", anchor: 4.25, beatTimes: Self.found.beatTimes)
        let early = addClip("early", anchor: 3.1)
        let checker = makeChecker()
        await checker.start([tapped, nudged, early], options: .init(replacesDifferent: true))?.value

        XCTAssertEqual([tapped, nudged, early].map(\.firstDownbeatSeconds), [2.31, 4.25, 3.1])
        for clip in [tapped, nudged, early] {
            XCTAssertNil(clip.phraseConfidence, clip.title)
            XCTAssertEqual(checker.log.note(for: clip), .setByHand, clip.title)
        }
        XCTAssertTrue(early.hasBeatAnalysis)
        let loaded = await script.loaded
        XCTAssertEqual(loaded, ["nudged", "early"], "A tapped 1 needs no detector to recognise")
    }

    func testADifferentGridIsReplacedOnlyWhenAsked() async {
        let clip = addClip("old", anchor: 1, beatTimes: [1, 2, 3])
        let checker = makeChecker()
        await checker.start([clip])?.value
        XCTAssertEqual(clip.beatTimes, [1, 2, 3])
        XCTAssertEqual(clip.firstDownbeatSeconds, 1)
        XCTAssertEqual(checker.log.note(for: clip), .different)

        await checker.start([clip], options: .init(replacesDifferent: true))?.value
        XCTAssertEqual(clip.beatTimes, Self.found.beatTimes)
        XCTAssertEqual(clip.firstDownbeatSeconds, 2.25)
        XCTAssertEqual(clip.phraseStanding, .sure)
        XCTAssertNil(checker.log.note(for: clip))
    }

    func testAReplacementThatFindsNothingKeepsTheOldGrid() async {
        let clip = addClip("beatless", anchor: 1, beatTimes: [1, 2, 3])
        await makeChecker().start([clip], options: .init(replacesDifferent: true))?.value
        XCTAssertEqual(clip.beatTimes, [1, 2, 3])
        XCTAssertEqual(clip.firstDownbeatSeconds, 1)
    }

    func testAnEditMadeDuringTheCheckWins() async throws {
        let edited = addClip("edited", anchor: 2.25, beatTimes: Self.found.beatTimes)
        let after = addClip("after")
        await script.hold("edited")
        let checker = makeChecker()
        let task = checker.start([edited, after])
        try await waitUntilHolding()
        edited.firstDownbeatSeconds = 4.25
        await script.release()
        await task?.value

        XCTAssertEqual(edited.firstDownbeatSeconds, 4.25)
        XCTAssertNil(edited.phraseConfidence)
        XCTAssertEqual(after.phraseStanding, .sure)
    }

    func testAClipDeletedDuringTheCheckIsPassedOver() async throws {
        let doomed = addClip("doomed")
        let after = addClip("after")
        try container.mainContext.save()
        await script.hold("doomed")
        let checker = makeChecker()
        let task = checker.start([doomed, after])
        try await waitUntilHolding()
        container.mainContext.delete(doomed)
        try container.mainContext.save()
        await script.release()
        await task?.value
        XCTAssertEqual(after.phraseStanding, .sure)
    }

    // MARK: - With the real detector

    /// The whole idea rests on the detector giving an untouched clip the
    /// same answer twice, through the store's rounding.
    func testTheRealDetectorAgreesWithItsOwnStoredGrid() throws {
        let samples = SyntheticAudio.phrasedTrack(bpm: 120, phrases: 4, phraseOffset: 12)
        let first = BeatDetector.analyzeSamples(samples, sampleRate: SyntheticAudio.sampleRate)
        let clip = addClip("real")
        clip.applyBeatAnalysis(first)
        try container.mainContext.save()
        let saved = try XCTUnwrap(stored(clip))

        let second = BeatDetector.analyzeSamples(samples, sampleRate: SyntheticAudio.sampleRate)
        XCTAssertFalse(BeatGridMatch.isTapped(anchor: saved.firstDownbeatSeconds, beatTimes: saved.beatTimes))
        XCTAssertEqual(
            BeatGridMatch(beatTimes: saved.beatTimes, anchor: saved.firstDownbeatSeconds, analysis: second),
            .same
        )
    }
}
