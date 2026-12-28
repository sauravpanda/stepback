@testable import StepBack
import XCTest

@MainActor
final class DrillTakeTests: XCTestCase {

    private let clip = DanceClip(title: "Social", assetIdentifier: "ASSET")

    private func beatRun() -> ListeningDrillState {
        var run = ListeningDrillState()
        run.begin(plan: ListeningDrillPlan(
            playbackStart: 0, scoredStarts: [4], targets: [4, 5, 6, 7], revealUntil: 4, endTime: 7.75
        ))
        return run
    }

    func testAScoredTakeKeepsEnoughToRebuildTheCardsHeadline() throws {
        var run = beatRun()
        run.recordTap(at: 4.02, speed: 0.75)
        run.recordTap(at: 5.08, speed: 0.75)
        run.recordTap(at: 6.20, speed: 0.75)
        run.finish(toleranceSeconds: 0.5)

        let take = try XCTUnwrap(DrillTake(finished: run, exercise: .tapTheBeat, clip: clip))
        XCTAssertEqual(take.clipTitle, "Social")
        XCTAssertEqual(take.clipID, clip.id)
        XCTAssertEqual(take.playbackSpeed, 0.75)
        XCTAssertEqual([take.hits, take.misses, take.falsePositives], [3, 1, 0])
        XCTAssertEqual([take.perfectHits, take.goodHits], [1, 1])
        XCTAssertEqual(try XCTUnwrap(take.averageOffsetMs), 100, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(take.offsetSpreadMs), 74.833, accuracy: 0.001)
        XCTAssertNil(take.answerCount)

        let record = try XCTUnwrap(DrillTakeRecord(take))
        XCTAssertEqual(record.headline, try XCTUnwrap(run.score).onBeatFraction)
        XCTAssertEqual(record.percent, 50)
    }

    func testPhraseTakesKeepWhatTheCardShowsAndWhatHistoryCompares() throws {
        var run = beatRun()
        run.recordTap(at: 4)
        run.recordTap(at: 5.18)
        run.finish(toleranceSeconds: 0.2)
        let take = try XCTUnwrap(DrillTake(finished: run, exercise: .phraseCatcher, clip: clip))
        let record = try XCTUnwrap(DrillTakeRecord(take))
        XCTAssertEqual(record.caughtFraction, run.score?.accuracy)
        XCTAssertEqual(record.percent, 20, "one on time, of four 1s and one stray")
    }

    func testAFindTheOneAnswerIsNotDressedUpAsAScore() throws {
        var run = ListeningDrillState()
        run.beginOpenEnded()
        run.answer(FindTheOneResult(offsetMs: -30, measurePosition: 3), speed: 1)
        let take = try XCTUnwrap(DrillTake(finished: run, exercise: .findTheOne, clip: clip))
        XCTAssertEqual([take.hits, take.misses, take.falsePositives], [0, 0, 0])
        XCTAssertNil(take.averageOffsetMs)
        XCTAssertEqual(take.answerCount, 3)
        XCTAssertEqual(take.answerOffsetMs, -30)
        XCTAssertEqual(DrillTakeRecord(take)?.answer, run.oneShot)
        XCTAssertEqual(DrillTakeRecord(take)?.percent, 0)
    }

    func testNothingIsKeptForUnfinishedUntappedOrSkippedTakes() {
        var run = beatRun()
        run.recordTap(at: 4)
        XCTAssertNil(DrillTake(finished: run, exercise: .tapTheBeat, clip: clip), "still running")
        run.reset()
        XCTAssertNil(DrillTake(finished: run, exercise: .tapTheBeat, clip: clip), "abandoned")

        run = beatRun()
        run.finish(toleranceSeconds: 0.5)
        XCTAssertNil(DrillTake(finished: run, exercise: .tapTheBeat, clip: clip), "no taps")

        run = beatRun()
        run.recordTap(at: 4)
        run.notePlayhead(from: 4, to: 8)
        run.finish(toleranceSeconds: 0.5)
        XCTAssertNil(DrillTake(finished: run, exercise: .tapTheBeat, clip: clip), "skipped ahead")
    }

    func testARetiredExerciseIsIgnoredRatherThanMisread() {
        let take = DrillTake(exercise: .tapTheBeat, clipTitle: "")
        take.exerciseRaw = "somethingNewer"
        XCTAssertNil(DrillTakeRecord(take))
    }
}
