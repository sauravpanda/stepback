@testable import StepBack
import XCTest

final class CountSubdivisionTests: XCTestCase {

    /// Beats one second apart, so a slot boundary lands on a tidy fraction.
    private let beats: [Double] = [0, 1, 2, 3]

    // MARK: - Shape

    func testSlotCountsPerBeat() {
        XCTAssertEqual(CountSubdivision.quarter.perBeat, 1)
        XCTAssertEqual(CountSubdivision.eighth.perBeat, 2)
        XCTAssertEqual(CountSubdivision.pairedEighth.perBeat, 2)
        XCTAssertEqual(CountSubdivision.swung.perBeat, 3)
        XCTAssertEqual(CountSubdivision.triplet.perBeat, 3)
        XCTAssertEqual(CountSubdivision.sixteenth.perBeat, 4)
    }

    func testOnlySwungHasASilentSlot() {
        XCTAssertEqual(CountSubdivision.swung.silentSlots, [1])
        for other in CountSubdivision.allCases where other != .swung {
            XCTAssertTrue(other.silentSlots.isEmpty, "\(other.rawValue) has no silent slot")
        }
    }

    func testOnlyTheTriplesHaveAStepBetweenBeats() {
        XCTAssertEqual(CountSubdivision.swung.stepSlot, 2)
        XCTAssertEqual(CountSubdivision.pairedEighth.stepSlot, 1)
        for other in CountSubdivision.allCases where ![.swung, .pairedEighth].contains(other) {
            XCTAssertNil(other.stepSlot, other.rawValue)
        }
    }

    // MARK: - Syllables

    func testEverySubdivisionSlotHasAName() {
        for subdivision in CountSubdivision.allCases {
            for slot in 1..<max(1, subdivision.perBeat) {
                XCTAssertNotNil(subdivision.syllable(at: slot), "\(subdivision.rawValue) slot \(slot)")
            }
        }
    }

    func testSyllablesReadTheWayTheyreCounted() {
        XCTAssertEqual((1...3).compactMap { CountSubdivision.sixteenth.syllable(at: $0) }, ["e", "&", "a"])
        XCTAssertEqual((1...2).compactMap { CountSubdivision.triplet.syllable(at: $0) }, ["trip", "let"])
        XCTAssertEqual(CountSubdivision.swung.syllable(at: 2), "a")
    }

    func testTheBeatAndOutOfRangeSlotsHaveNoSyllable() {
        XCTAssertNil(CountSubdivision.sixteenth.syllable(at: 0))
        XCTAssertNil(CountSubdivision.eighth.syllable(at: 2))
        XCTAssertNil(CountSubdivision.quarter.syllable(at: 1))
    }

    // MARK: - Count lane

    func testLaneCountsWrapAroundTheEight() {
        let counts = (0..<10).map {
            CountLaneGeometry.count(ofBeat: $0, anchorIndex: 2, countLength: 8)
        }
        XCTAssertEqual(counts, [7, 8, 1, 2, 3, 4, 5, 6, 7, 8])
        XCTAssertNil(CountLaneGeometry.count(ofBeat: 3, anchorIndex: nil, countLength: 8))
    }

    func testCountChangesOnTheBeatNotHalfABeatEarly() {
        func count(_ time: Double) -> Int? {
            CountLaneGeometry.count(at: time, beatTimes: [1, 2, 3], anchorIndex: 0, countLength: 8)
        }
        XCTAssertNil(count(0.9))
        XCTAssertEqual(count(1), 1)
        XCTAssertEqual(count(1.95), 1)
        XCTAssertEqual(count(2), 2)
        XCTAssertEqual(count(9), 3)
        XCTAssertNil(CountLaneGeometry.count(at: 2, beatTimes: [1, 2], anchorIndex: nil, countLength: 8))
    }

    func testSwungLaneShowsTheANotTheAnd() {
        let marks = CountLaneGeometry.marks(
            beatTimes: [0, 3, 6],
            in: 0...5.5,
            subdivision: .swung,
            anchorIndex: 0,
            countLength: 8
        )
        XCTAssertEqual(marks, [
            CountLaneMark(time: 0, kind: .beat(count: 1)),
            CountLaneMark(time: 2, kind: .subdivision(slot: 2)),
            CountLaneMark(time: 3, kind: .beat(count: 2)),
            CountLaneMark(time: 5, kind: .subdivision(slot: 2))
        ])
    }

    func testLaneKeepsSubdivisionsOfABeatThatScrolledOff() {
        // Beat 0 is behind the window, but its "&" at 0.5 is still on screen.
        let marks = CountLaneGeometry.marks(
            beatTimes: [0, 1, 2],
            in: 0.4...1.1,
            subdivision: .eighth,
            anchorIndex: 0,
            countLength: 8
        )
        XCTAssertEqual(marks, [
            CountLaneMark(time: 0.5, kind: .subdivision(slot: 1)),
            CountLaneMark(time: 1, kind: .beat(count: 2))
        ])
    }

    func testLaneIsEmptyWithoutAGrid() {
        XCTAssertTrue(
            CountLaneGeometry.marks(
                beatTimes: [], in: 0...2,
                subdivision: .sixteenth, anchorIndex: nil, countLength: 8
            ).isEmpty
        )
    }

    func testSlotSpacingFollowsTheCurrentBeat() {
        XCTAssertEqual(CountLaneGeometry.slotSpacing(beatTimes: [0, 2, 3], near: 0.5, perBeat: 4), 0.5)
        XCTAssertEqual(CountLaneGeometry.slotSpacing(beatTimes: [0, 2, 3], near: 2.5, perBeat: 2), 0.5)
        XCTAssertEqual(CountLaneGeometry.slotSpacing(beatTimes: [0], near: 0, perBeat: 2), 0)
    }

    // MARK: - subdivide

    func testSubdivideInsertsEvenlySpacedSlots() {
        XCTAssertEqual(
            PhraseGrid.subdivide(beatTimes: [0, 1], perBeat: 4),
            [0, 0.25, 0.5, 0.75, 1]
        )
    }

    func testSubdivideHandlesTriplets() {
        let result = PhraseGrid.subdivide(beatTimes: [0, 3], perBeat: 3)
        XCTAssertEqual(result.count, 4)
        XCTAssertEqual(result[1], 1, accuracy: 1e-9)
        XCTAssertEqual(result[2], 2, accuracy: 1e-9)
    }

    func testSubdivideLeavesQuartersAlone() {
        XCTAssertEqual(PhraseGrid.subdivide(beatTimes: beats, perBeat: 1), beats)
    }

    func testSubdivideFollowsUnevenSpacing() {
        XCTAssertEqual(
            PhraseGrid.subdivide(beatTimes: [0, 2, 3], perBeat: 2),
            [0, 1, 2, 2.5, 3]
        )
    }

    func testSubdivideKeepsEveryOriginalBeat() {
        let result = PhraseGrid.subdivide(beatTimes: beats, perBeat: 4)
        for beat in beats {
            XCTAssertTrue(
                result.contains { abs($0 - beat) < 1e-9 },
                "original beat \(beat) must survive subdivision"
            )
        }
    }

    func testSubdivideIsSafeOnATinyGrid() {
        XCTAssertEqual(PhraseGrid.subdivide(beatTimes: [], perBeat: 4), [])
        XCTAssertEqual(PhraseGrid.subdivide(beatTimes: [1], perBeat: 4), [1])
    }

    // MARK: - clickPlan

    func testSwungClicksTheBeatAndTheLateA() {
        let plan = PhraseGrid.clickPlan(
            beatTimes: [0, 3, 6],
            subdivision: .swung,
            anchor: 0,
            beatsPerMeasure: 4
        )
        // The "&" at 1 and 4 is dropped; the "a" sits two-thirds through.
        XCTAssertEqual(plan.times, [0, 2, 3, 5, 6])
        XCTAssertEqual(plan.subdivisions, [1, 3])
        XCTAssertEqual(plan.downbeats, [0])
    }

    func testDroppingSilentSlotsKeepsDownbeatsOnTheBeat() {
        let beats = (0...8).map(Double.init)
        let plan = PhraseGrid.clickPlan(
            beatTimes: beats,
            subdivision: .swung,
            anchor: 0,
            beatsPerMeasure: 4
        )
        XCTAssertEqual(plan.downbeats.map { plan.times[$0] }.sorted(), [0, 4, 8])
    }

    func testSlotsBeforeTheAnchorKeepTheirRoles() {
        let plan = PhraseGrid.clickPlan(
            beatTimes: [0, 3, 6],
            subdivision: .swung,
            anchor: 3,
            beatsPerMeasure: 4
        )
        XCTAssertEqual(plan.times, [0, 2, 3, 5, 6])
        XCTAssertEqual(plan.subdivisions.map { plan.times[$0] }.sorted(), [2, 5])
        XCTAssertEqual(plan.downbeats.map { plan.times[$0] }, [3])
    }

    func testPairedSwingClicksTheAOnlyAfterOddCounts() {
        let plan = PhraseGrid.clickPlan(
            beatTimes: (0...8).map { Double($0 * 3) },
            subdivision: .swung,
            anchor: 0,
            beatsPerMeasure: 8,
            phrasing: .pairs
        )
        // 1 a 2, 3 a 4, 5 a 6, 7 a 8, 1 — three seconds to the beat.
        XCTAssertEqual(plan.times, [0, 2, 3, 6, 8, 9, 12, 14, 15, 18, 20, 21, 24])
        XCTAssertEqual(plan.subdivisions.map { plan.times[$0] }.sorted(), [2, 8, 14, 20])
        XCTAssertEqual(plan.downbeats.map { plan.times[$0] }.sorted(), [0, 24])
    }

    func testPairsAreCountedFromTheAnchorInBothDirections() {
        // The 1 is at 9, so the beats before it are 6, 7 and 8.
        let plan = PhraseGrid.clickPlan(
            beatTimes: [0, 3, 6, 9, 12, 15],
            subdivision: .swung,
            anchor: 9,
            beatsPerMeasure: 8,
            phrasing: .pairs
        )
        XCTAssertEqual(plan.subdivisions.map { plan.times[$0] }.sorted(), [5, 11])
    }

    func testPairedLaneLeavesTheSeamEmpty() {
        // Counts 7, 8, 1, 2.
        let marks = CountLaneGeometry.marks(
            beatTimes: [0, 3, 6, 9],
            in: 0...9,
            subdivision: .swung,
            anchorIndex: 2,
            countLength: 8,
            phrasing: .pairs
        )
        XCTAssertEqual(marks, [
            CountLaneMark(time: 0, kind: .beat(count: 7)),
            CountLaneMark(time: 2, kind: .subdivision(slot: 2)),
            CountLaneMark(time: 3, kind: .beat(count: 8)),
            CountLaneMark(time: 6, kind: .beat(count: 1)),
            CountLaneMark(time: 8, kind: .subdivision(slot: 2)),
            CountLaneMark(time: 9, kind: .beat(count: 2))
        ])
    }

    func testPairedPhrasingLeavesTheOtherCountsAlone() {
        for subdivision in CountSubdivision.allCases where subdivision != .swung {
            func plan(_ phrasing: SwingPhrasing) -> ClickPlan {
                PhraseGrid.clickPlan(
                    beatTimes: beats, subdivision: subdivision, anchor: 0, beatsPerMeasure: 8, phrasing: phrasing
                )
            }
            XCTAssertEqual(plan(.pairs), plan(.everyBeat), subdivision.rawValue)
            XCTAssertEqual(subdivision.label(.pairs), subdivision.label)
        }
    }

    func testOnlyThePairedSwingChangesItsLabel() {
        XCTAssertEqual(CountSubdivision.swung.label(.pairs), "1 & a 2  3 & a 4")
        XCTAssertEqual(CountSubdivision.swung.label(.everyBeat), "1 (&) a 2")
        XCTAssertEqual(CountSubdivision.swung.rawValue, "swung", "the saved setting must survive")
    }

    func testListensSwingStillPutsAnAAfterEveryBeat() {
        let plan = PhraseGrid.clickPlan(
            beatTimes: (0...8).map { Double($0 * 3) },
            subdivision: .swung,
            anchor: 0,
            beatsPerMeasure: 4
        )
        XCTAssertEqual(plan.times, [0, 2, 3, 5, 6, 8, 9, 11, 12, 14, 15, 17, 18, 20, 21, 23, 24])
        XCTAssertEqual(plan.downbeats.map { plan.times[$0] }.sorted(), [0, 12, 24])
    }

    func testEvenSubdivisionsClickEverySlot() {
        let plan = PhraseGrid.clickPlan(
            beatTimes: [0, 1, 2],
            subdivision: .eighth,
            anchor: 0,
            beatsPerMeasure: 4
        )
        XCTAssertEqual(plan.times, [0, 0.5, 1, 1.5, 2])
        XCTAssertEqual(plan.subdivisions, [1, 3])
        XCTAssertEqual(plan.downbeats, [0])
    }
}

/// "1 & 2, 3 & 4": the triple step counted straight.
final class StraightTripleCountTests: XCTestCase {

    func testStraightTripleClicksTheAndHalfwayAfterOddCountsOnly() {
        let plan = PhraseGrid.clickPlan(
            beatTimes: (0...8).map(Double.init),
            subdivision: .pairedEighth,
            anchor: 0,
            beatsPerMeasure: 8,
            phrasing: .pairs
        )
        // 1 & 2, 3 & 4, 5 & 6, 7 & 8, 1.
        XCTAssertEqual(plan.times, [0, 0.5, 1, 2, 2.5, 3, 4, 4.5, 5, 6, 6.5, 7, 8])
        XCTAssertEqual(plan.subdivisions.map { plan.times[$0] }.sorted(), [0.5, 2.5, 4.5, 6.5])
        XCTAssertEqual(plan.downbeats.map { plan.times[$0] }.sorted(), [0, 8])
    }

    func testStraightTripleIsOfferedOnlyBesideThePairedSwing() {
        XCTAssertEqual(CountSubdivision.options(for: .pairs), CountSubdivision.allCases)
        XCTAssertEqual(
            CountSubdivision.options(for: .everyBeat), [.quarter, .eighth, .swung, .triplet, .sixteenth]
        )
        XCTAssertEqual(CountSubdivision.pairedEighth.label(.pairs), "1 & 2  3 & 4")
    }
}
