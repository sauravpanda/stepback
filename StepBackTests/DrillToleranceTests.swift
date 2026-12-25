@testable import StepBack
import XCTest

final class DrillToleranceTests: XCTestCase {

    private enum Quality { case good, fair, poor }

    private func take(
        _ quality: Quality,
        minute: Int,
        speed: Double? = 1,
        exercise: ListeningExercise = .tapTheBeat
    ) -> DrillTakeRecord {
        let hits = switch quality {
        case .good: 95
        case .fair: 65
        case .poor: 20
        }
        return DrillTakeRecord(
            date: Date(timeIntervalSince1970: Double(minute) * 60),
            exercise: exercise,
            speed: speed,
            hits: hits,
            misses: 100 - hits,
            cleanHits: hits
        )
    }

    private func series(_ qualities: [Quality]) -> [DrillTakeRecord] {
        qualities.enumerated().map { take($0.element, minute: $0.offset) }
    }

    private func level(_ qualities: [Quality]) -> Int {
        DrillTolerance.level(after: series(qualities))
    }

    // MARK: - Adapting

    func testStartsAtTheMostForgivingWindow() {
        XCTAssertEqual(level([]), 0)
        XCTAssertEqual(DrillTolerance.fraction(atLevel: 0), 0.5)
    }

    func testGoodTakesTightenOneNotchPerThree() {
        XCTAssertEqual(level([.good, .good]), 0)
        XCTAssertEqual(level([.good, .good, .good]), 1)
        XCTAssertEqual(level([.good, .good, .good, .good, .good]), 1, "the new window needs three of its own")
        XCTAssertEqual(level(Array(repeating: .good, count: 6)), 2)
    }

    func testPoorTakesEaseOff() {
        XCTAssertEqual(level([.good, .good, .good, .poor, .poor, .poor]), 0)
    }

    func testFairTakesLeaveTheWindowAlone() {
        XCTAssertEqual(level([.good, .good, .good] + Array(repeating: .fair, count: 9)), 1)
    }

    func testOneOddTakeNeverMovesTheWindow() {
        XCTAssertEqual(level([.fair, .fair, .good, .fair, .fair]), 0)
        XCTAssertEqual(level([.good, .good, .good, .fair, .fair, .poor, .fair, .fair]), 1)
    }

    /// Whatever the history, adding one take moves the window one notch at most.
    func testNoSingleTakeMovesMoreThanOneNotch() {
        let pattern: [Quality] = [.good, .good, .poor, .good, .good, .fair, .poor, .poor, .good, .poor, .good]
        let takes = series((0..<8).flatMap { _ in pattern })
        for count in 1...takes.count {
            let before = DrillTolerance.level(after: Array(takes.prefix(count - 1)))
            let after = DrillTolerance.level(after: Array(takes.prefix(count)))
            XCTAssertLessThanOrEqual(abs(after - before), 1)
        }
    }

    func testStaysWithinItsLimits() {
        let tightest = level(Array(repeating: .good, count: 100))
        XCTAssertEqual(tightest, DrillTolerance.tightestLevel)
        XCTAssertEqual(DrillTolerance.fraction(atLevel: tightest), 0.25, accuracy: 1e-9)
        XCTAssertEqual(level(Array(repeating: .poor, count: 100)), 0)
        XCTAssertEqual(DrillTolerance.fraction(atLevel: -3), 0.5)
        XCTAssertEqual(DrillTolerance.fraction(atLevel: 99), 0.25, accuracy: 1e-9)
    }

    func testLooseTapsDontTightenEvenWhenAllAreCaught() {
        // What random tapping looks like through a half-beat window.
        let loose = (0..<9).map { minute in
            DrillTakeRecord(
                date: Date(timeIntervalSince1970: Double(minute)), exercise: .tapTheBeat, hits: 32, cleanHits: 15
            )
        }
        XCTAssertEqual(DrillTolerance.level(after: loose), 0)
    }

    func testEachExerciseAndSpeedAdaptsOnItsOwn() {
        let records = series([.good, .good, .good])
        XCTAssertEqual(DrillTolerance.level(for: .tapTheBeat, speed: 1, in: records), 1)
        XCTAssertEqual(DrillTolerance.level(for: .tapTheBeat, speed: 0.5, in: records), 0)
        XCTAssertEqual(DrillTolerance.level(for: .countItOut, speed: 1, in: records), 0)
        XCTAssertEqual(DrillTolerance.level(for: .findTheOne, speed: 1, in: records), 0)
    }

    // MARK: - Seconds

    func testWindowScalesWithTempoButKeepsGoodTaps() {
        XCTAssertEqual(DrillTolerance.seconds(atLevel: 0, bpm: 120), 0.25, accuracy: 1e-9)
        XCTAssertEqual(DrillTolerance.seconds(atLevel: 5, bpm: 120), 0.125, accuracy: 1e-9)
        XCTAssertEqual(DrillTolerance.seconds(atLevel: 5, bpm: 180), 0.12, accuracy: 1e-9, "floor")
        XCTAssertEqual(DrillTolerance.seconds(atLevel: 5, bpm: 300), 0.1, accuracy: 1e-9, "half a beat")
        XCTAssertEqual(DrillTolerance.seconds(atLevel: 0, bpm: 0), 0)
    }

    func testThePlanCarriesTheWindowForTheWholeTake() throws {
        let plan = try XCTUnwrap(ListeningDrillPlanner.plan(
            phraseStarts: [0, 4, 8],
            startIndex: 0,
            shape: DrillShape(leadPhrases: 1, scoredPhrases: 1, toleranceSeconds: 0.225),
            duration: 20
        ))
        XCTAssertEqual(plan.toleranceSeconds, 0.225)
    }

    // MARK: - Saying so

    func testAChangeIsReportedOnlyByTheTakeThatCausedIt() throws {
        let takes = series([.good, .good, .good, .good])
        XCTAssertNil(DrillTolerance.change(after: takes[1], in: takes, bpm: 120))
        let change = try XCTUnwrap(DrillTolerance.change(after: takes[2], in: takes, bpm: 120))
        XCTAssertEqual(change.from, 0.25, accuracy: 1e-9)
        XCTAssertEqual(change.to, 0.225, accuracy: 1e-9)
        XCTAssertNil(DrillTolerance.change(after: takes[3], in: takes, bpm: 120))
        XCTAssertEqual(
            CatchWindowText.title(change),
            "Next take is a little stricter: within 225ms, was 250ms"
        )
    }

    func testEasingOffIsReportedAsMoreRoom() throws {
        let takes = series([.good, .good, .good, .poor, .poor, .poor])
        let change = try XCTUnwrap(DrillTolerance.change(after: takes[5], in: takes, bpm: 120))
        XCTAssertFalse(change.isTighter)
        XCTAssertTrue(CatchWindowText.title(change).contains("more forgiving"))
    }

    func testAChangeTheFloorHidesIsNotAnnounced() {
        let takes = series(Array(repeating: .good, count: 15))
        XCTAssertNil(DrillTolerance.change(after: takes[14], in: takes, bpm: 180))
        XCTAssertNotNil(DrillTolerance.change(after: takes[14], in: takes, bpm: 120))
    }

    // MARK: - Comparable history

    /// The same taps marked at every window must read the same in history.
    func testTheSameTapsScoreTheSameWhateverTheWindow() throws {
        let targets = (0..<8).map { Double($0) * 4 }
        // Early, late, loose, very loose, skipped, and a stray in between.
        let offsets: [Double?] = [-0.03, 0.08, 0.119, 0.14, -0.2, 0.24, nil, 0.01]
        let taps = zip(targets, offsets).compactMap { target, offset in offset.map { target + $0 } } + [6]
        let clip = DanceClip(title: "Social", assetIdentifier: "ASSET")

        for exercise in ListeningExercise.allCases where exercise.isContinuous {
            var caught: Set<Double> = []
            var percents: Set<Int> = []
            for level in 0...DrillTolerance.tightestLevel {
                var run = ListeningDrillState()
                run.begin(plan: ListeningDrillPlan(
                    playbackStart: 0, scoredStarts: targets, revealUntil: 0, endTime: 40
                ))
                taps.sorted().forEach { run.recordTap(at: $0) }
                run.finish(toleranceSeconds: DrillTolerance.seconds(atLevel: level, bpm: 120))
                let take = try XCTUnwrap(DrillTake(finished: run, exercise: exercise, clip: clip))
                let record = try XCTUnwrap(DrillTakeRecord(take))
                caught.insert(record.caughtFraction)
                percents.insert(record.percent)
            }
            XCTAssertGreaterThan(caught.count, 1, "the window should matter to the take itself")
            XCTAssertEqual(percents.count, 1, "but not to its place in history: \(exercise)")
        }
    }

    func testMashingThePadDoesntPayInHistory() {
        let clean = DrillTakeRecord(date: .now, exercise: .phraseCatcher, hits: 8, cleanHits: 8)
        var mashed = clean
        mashed.falsePositives = 24
        XCTAssertEqual(clean.percent, 100)
        XCTAssertEqual(mashed.percent, 25)
    }
}
