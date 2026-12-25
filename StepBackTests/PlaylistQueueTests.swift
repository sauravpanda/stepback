@testable import StepBack
import XCTest

final class PlaylistQueueTests: XCTestCase {

    private let steps = ["Whip", "Tuck", "Pass"].map(PlaylistQueueTests.step)

    private static func step(_ title: String) -> PlaylistStep {
        PlaylistStep(
            id: UUID(), title: title, clipID: UUID(), clipTitle: "Clip",
            startSeconds: 0, endSeconds: 1, speed: 1,
            assetIdentifier: "", cloudAssetIdentifier: nil, localFileURL: nil
        )
    }

    private func queue(at index: Int? = nil, repeating mode: PlaylistRepeat = .off) -> PlaylistQueue {
        var queue = PlaylistQueue(steps: steps)
        queue.repeatMode = mode
        if let index { queue.select(steps[index].id) }
        return queue
    }

    // MARK: - Advancing

    func testPlaysEveryStepInOrderThenEnds() {
        var queue = queue()
        XCTAssertNil(queue.current)
        XCTAssertEqual(queue.selectFirst()?.title, "Whip")
        XCTAssertEqual(queue.advanceAfterFinishing()?.title, "Tuck")
        XCTAssertEqual(queue.advanceAfterFinishing()?.title, "Pass")
        XCTAssertNil(queue.advanceAfterFinishing())
        XCTAssertNil(queue.currentID)
        XCTAssertEqual(queue.selectFirst()?.title, "Whip", "it can be played again")
    }

    func testRepeatAllGoesBackToTheTop() {
        var queue = queue(at: 2, repeating: .all)
        XCTAssertEqual(queue.upcoming?.title, "Whip")
        XCTAssertEqual(queue.advanceAfterFinishing()?.title, "Whip")
    }

    func testRepeatAllWithOneStepPlaysItAgain() {
        var queue = PlaylistQueue(steps: [steps[0]])
        queue.repeatMode = .all
        queue.selectFirst()
        XCTAssertEqual(queue.advanceAfterFinishing(), steps[0])
    }

    func testRepeatOneHoldsUntilNextIsPressed() {
        var queue = queue(at: 0, repeating: .one)
        XCTAssertEqual(queue.advanceAfterFinishing()?.title, "Whip")
        XCTAssertEqual(queue.skipForward()?.title, "Tuck")
    }

    func testNextStopsAtTheLastStep() {
        var queue = queue(at: 2)
        XCTAssertNil(queue.skipForward())
        XCTAssertEqual(queue.current?.title, "Pass", "pressing Next at the end doesn't lose the place")
        queue.repeatMode = .all
        XCTAssertEqual(queue.skipForward()?.title, "Whip")
    }

    func testPreviousStopsAtTheFirstStep() {
        var queue = queue(at: 1)
        XCTAssertEqual(queue.skipBackward()?.title, "Whip")
        XCTAssertEqual(queue.skipBackward()?.title, "Whip")
        queue.repeatMode = .all
        XCTAssertEqual(queue.skipBackward()?.title, "Pass")
    }

    func testEmptyRoutineHasNothingToPlay() {
        var queue = PlaylistQueue()
        XCTAssertNil(queue.selectFirst())
        XCTAssertNil(queue.advanceAfterFinishing())
        XCTAssertNil(queue.skipForward())
        XCTAssertNil(queue.skipBackward())
    }

    // MARK: - Videos that won't open

    func testAFailedStepIsPassedOver() {
        var queue = queue(at: 1)
        XCTAssertEqual(queue.advanceAfterFailure()?.title, "Pass")
        XCTAssertEqual(queue.skipBackward()?.title, "Whip", "not back to the one that failed")
        XCTAssertEqual(queue.upcoming?.title, "Pass")
    }

    func testARepeatingRoutineWhereNothingOpensEnds() {
        var queue = queue(at: 0, repeating: .all)
        XCTAssertNotNil(queue.advanceAfterFailure())
        XCTAssertNotNil(queue.advanceAfterFailure())
        XCTAssertNil(queue.advanceAfterFailure())
        XCTAssertEqual(queue.unplayableIDs.count, 3)
    }

    func testPickingAFailedStepTriesItAgain() {
        var queue = queue(at: 1)
        queue.advanceAfterFailure()
        XCTAssertEqual(queue.select(steps[1].id)?.title, "Tuck")
        XCTAssertTrue(queue.unplayableIDs.isEmpty)
    }

    // MARK: - Editing while playing

    func testReorderingKeepsTheCurrentStep() {
        var queue = queue(at: 0)
        queue.replaceSteps([steps[1], steps[0], steps[2]])
        XCTAssertEqual(queue.current?.title, "Whip")
        XCTAssertEqual(queue.upcoming?.title, "Pass")
    }

    func testRemovingTheCurrentStepMovesToTheNextSurvivor() {
        var queue = queue(at: 0)
        queue.replaceSteps([steps[2]])
        XCTAssertEqual(queue.current?.title, "Pass")
    }

    func testRemovingTheCurrentLastStepEndsTheRoutine() {
        var queue = queue(at: 2)
        queue.replaceSteps([steps[0], steps[1]])
        XCTAssertNil(queue.currentID)
    }
}
