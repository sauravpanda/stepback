@testable import StepBack
import XCTest

final class DrillProgressTests: XCTestCase {

    /// A Tap the Beat take scoring `percent`, `minute` minutes in.
    private func take(
        _ percent: Int,
        minute: Int,
        bias: Double? = nil,
        speed: Double? = 1,
        exercise: ListeningExercise = .tapTheBeat
    ) -> DrillTakeRecord {
        DrillTakeRecord(
            date: Date(timeIntervalSince1970: Double(minute) * 60),
            exercise: exercise,
            speed: speed,
            hits: percent,
            misses: 100 - percent,
            cleanHits: percent,
            averageOffsetMs: bias
        )
    }

    private func series(_ percents: [Int], bias: Double? = nil) -> [DrillTakeRecord] {
        percents.enumerated().map { take($0.element, minute: $0.offset, bias: bias) }
    }

    private func answers(_ found: [Bool]) -> [DrillTakeRecord] {
        found.enumerated().map { index, isOne in
            DrillTakeRecord(
                date: Date(timeIntervalSince1970: Double(index) * 60),
                exercise: .findTheOne,
                answer: FindTheOneResult(offsetMs: 10, measurePosition: isOne ? 1 : 3)
            )
        }
    }

    // MARK: - Shared scoring

    func testSpreadIgnoresBias() throws {
        let steady = PhraseScore(hits: 2, offsetsMs: [80, 80])
        XCTAssertEqual(steady.offsetSpreadMs, 0)
        let loose = PhraseScore(hits: 2, offsetsMs: [-50, 50])
        XCTAssertEqual(try XCTUnwrap(loose.offsetSpreadMs), 50, accuracy: 0.001)
        XCTAssertNil(PhraseScore(hits: 1, offsetsMs: [10]).offsetSpreadMs)
    }

    // MARK: - Comparable takes

    func testTakesMatchExerciseAndSpeedOldestFirst() {
        let records = [
            take(70, minute: 3),
            take(50, minute: 1),
            take(90, minute: 2, speed: 0.5),
            take(80, minute: 4, speed: nil),
            take(10, minute: 5, exercise: .countItOut)
        ]
        XCTAssertEqual(
            DrillProgress.takes(of: .tapTheBeat, speed: 1, in: records).map(\.percent),
            [50, 70]
        )
        XCTAssertEqual(DrillProgress.takes(of: .tapTheBeat, speed: nil, in: records), [])
        XCTAssertEqual(DrillProgress.speeds(of: .tapTheBeat, in: records), [1, 0.5])
    }

    // MARK: - Comparison

    func testComparisonNeedsAFullWindowBeforeGivingARange() {
        let records = series([50, 60, 55, 58])
        let latest = take(99, minute: 10)
        let result = DrillProgress.comparison(for: latest, in: records + [latest])
        XCTAssertEqual(result.standing, .tooFew)
        XCTAssertEqual(result.previous?.percent, 58)
        XCTAssertNil(result.range)
    }

    func testComparisonPlacesATakeAgainstTheLastFive() {
        let records = series([5, 50, 60, 55, 58, 52])
        func standing(_ percent: Int) -> DrillComparison.Standing {
            DrillProgress.comparison(for: take(percent, minute: 10), in: records).standing
        }
        XCTAssertEqual(DrillProgress.comparison(for: take(60, minute: 10), in: records).range, 50...60)
        XCTAssertEqual(standing(61), .above)
        XCTAssertEqual(standing(60), .within, "a tie isn't higher")
        XCTAssertEqual(standing(50), .within)
        XCTAssertEqual(standing(49), .below)
    }

    func testComparisonIgnoresLaterTakes() {
        let records = series([50, 60])
        XCTAssertNil(DrillProgress.comparison(for: records[0], in: records).previous)
    }

    // MARK: - Trend

    func testNoTrendBeforeTwoFullBlocks() {
        XCTAssertEqual(DrillProgress.trend(of: []), .notEnough(have: 0, need: 10))
        XCTAssertEqual(
            DrillProgress.trend(of: series([10, 20, 30, 40, 50, 60, 70, 80, 90])),
            .notEnough(have: 9, need: 10)
        )
    }

    func testASteadyRiseIsAnImprovement() {
        XCTAssertEqual(
            DrillProgress.trend(of: series([40, 42, 38, 41, 39, 60, 62, 58, 61, 59])),
            .improving(from: 40, to: 60)
        )
        XCTAssertEqual(
            DrillProgress.trend(of: series([60, 62, 58, 61, 59, 40, 42, 38, 41, 39])),
            .slipping(from: 60, to: 40)
        )
    }

    func testScatterLargerThanTheRiseIsNotAnImprovement() {
        XCTAssertEqual(
            DrillProgress.trend(of: series([20, 80, 30, 70, 50, 40, 90, 30, 85, 55])),
            .noClearChange(from: 50, to: 60)
        )
    }

    func testATinyConsistentRiseIsNotNews() {
        XCTAssertEqual(
            DrillProgress.trend(of: series([50, 50, 50, 50, 50, 53, 53, 53, 53, 53])),
            .noClearChange(from: 50, to: 53)
        )
    }

    func testFindTheOneNeedsTwentyAnswersAndARealJump() {
        let none = [Bool](repeating: false, count: 10)
        XCTAssertEqual(DrillProgress.trend(of: answers(none)), .notEnough(have: 10, need: 20))
        let lucky = none.dropLast(2) + [true, true]
        XCTAssertEqual(DrillProgress.trend(of: answers(none + lucky)), .noClearChange(from: 0, to: 20))
        let solid = [Bool](repeating: true, count: 8) + [false, false]
        XCTAssertEqual(DrillProgress.trend(of: answers(none + solid)), .improving(from: 0, to: 80))
    }

    // MARK: - Summary

    func testSummaryCoversTheLastFiveAndWeighsBiasByHits() throws {
        var records = series([0, 50, 50, 50, 50])
        records.append(take(100, minute: 9, bias: 40))
        records[1].averageOffsetMs = -20
        records[1].offsetSpreadMs = 30
        let summary = try XCTUnwrap(DrillProgress.summary(of: records))
        XCTAssertEqual(summary.count, 5)
        XCTAssertEqual(summary.averagePercent, 60)
        XCTAssertEqual(try XCTUnwrap(summary.biasMs), 20, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(summary.spreadMs), 30, accuracy: 0.001)
        XCTAssertNil(DrillProgress.summary(of: []))
    }

    // MARK: - Wording

    func testComparisonWordingStaysFactual() {
        let first = take(50, minute: 0, bias: -20)
        XCTAssertEqual(DrillProgressText.comparison(for: first, in: [first]).title, "First Tap the Beat take")

        let second = take(90, minute: 1, bias: 5)
        XCTAssertEqual(
            DrillProgressText.comparison(for: second, in: [first, second]).title,
            "Last take: 50%, 20ms early"
        )

        let sixth = take(90, minute: 9, bias: 5)
        let lines = DrillProgressText.comparison(for: sixth, in: series([50, 60, 55, 58, 52], bias: -20))
        XCTAssertEqual(lines.title, "Higher than your last 5 takes (50–60%)")
        XCTAssertEqual(lines.detail, "On average 5ms late this time; 20ms early across those 5.")
    }

    func testPhraseDrillWordingSaysWhichFigureItMeans() {
        let first = take(50, minute: 0, exercise: .countItOut)
        let second = take(90, minute: 1, exercise: .countItOut)
        XCTAssertEqual(
            DrillProgressText.comparison(for: first, in: [first]).title,
            "First Count It Out take: 50% on time"
        )
        XCTAssertEqual(
            DrillProgressText.comparison(for: second, in: [first, second]).title,
            "90% on time. Last take: 50% on time"
        )
    }

    func testFindTheOneWordingCountsAnswers() {
        let records = answers([true, false, true])
        XCTAssertEqual(
            DrillProgressText.comparison(for: records[2], in: records).title,
            "Found the one in 2 of your last 3"
        )
    }

    func testOffsetWording() {
        XCTAssertEqual(DrillProgressText.offset(-8.4), "8ms early")
        XCTAssertEqual(DrillProgressText.offset(32), "32ms late")
        XCTAssertEqual(DrillProgressText.offset(0.3), "0ms")
    }
}
