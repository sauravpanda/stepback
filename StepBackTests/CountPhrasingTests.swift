@testable import StepBack
import XCTest

/// Counting in twos: "1 & 2, 3 & 4", with nothing between the pairs.
final class CountPhrasingTests: XCTestCase {

    /// Six seconds to the beat, so an "&" at half and an "a" at two thirds
    /// both land on whole numbers.
    private func beats(_ count: Int) -> [Double] {
        (0..<count).map { Double($0 * 6) }
    }

    private func plan(
        _ subdivision: CountSubdivision,
        beatTimes: [Double],
        anchor: Double?,
        phrasing: CountPhrasing = .pairs
    ) -> ClickPlan {
        PhraseGrid.clickPlan(
            beatTimes: beatTimes,
            subdivision: subdivision,
            anchor: anchor,
            beatsPerMeasure: 4,
            phrasing: phrasing
        )
    }

    private func subdivisionTimes(_ plan: ClickPlan) -> [Double] {
        plan.subdivisions.map { plan.times[$0] }.sorted()
    }

    // MARK: - Click times

    func testEighthsClickTheAndOnlyInsideEachPair() {
        let result = plan(.eighth, beatTimes: beats(9), anchor: 0)
        XCTAssertEqual(result.times, [0, 3, 6, 12, 15, 18, 24, 27, 30, 36, 39, 42, 48])
        XCTAssertEqual(subdivisionTimes(result), [3, 15, 27, 39])
        XCTAssertEqual(result.downbeats.map { result.times[$0] }.sorted(), [0, 24, 48])
    }

    func testSwungClicksTheAOnlyInsideEachPair() {
        let result = plan(.swung, beatTimes: beats(9), anchor: 0)
        XCTAssertEqual(result.times, [0, 4, 6, 12, 16, 18, 24, 28, 30, 36, 40, 42, 48])
        XCTAssertEqual(subdivisionTimes(result), [4, 16, 28, 40])
        XCTAssertEqual(result.downbeats.map { result.times[$0] }.sorted(), [0, 24, 48])
    }

    func testPairsRunBothWaysFromAOneInTheMiddle() {
        // The 1 is the beat at 18, so the three before it are 6, 7 and 8.
        XCTAssertEqual(subdivisionTimes(plan(.eighth, beatTimes: beats(7), anchor: 18)), [9, 21, 33])
        XCTAssertEqual(subdivisionTimes(plan(.swung, beatTimes: beats(7), anchor: 18)), [10, 22, 34])
    }

    func testMovingTheOneByABeatSwapsThePairs() {
        XCTAssertEqual(subdivisionTimes(plan(.eighth, beatTimes: beats(7), anchor: 24)), [3, 15, 27])
        XCTAssertEqual(subdivisionTimes(plan(.swung, beatTimes: beats(7), anchor: 24)), [4, 16, 28])
    }

    func testWithoutAOneEveryBeatIsSubdivided() {
        for subdivision in CountSubdivision.allCases {
            XCTAssertEqual(
                plan(subdivision, beatTimes: beats(5), anchor: nil),
                plan(subdivision, beatTimes: beats(5), anchor: 0, phrasing: .everyBeat),
                subdivision.rawValue
            )
        }
        XCTAssertEqual(subdivisionTimes(plan(.eighth, beatTimes: beats(4), anchor: nil)), [3, 9, 15])
        XCTAssertEqual(subdivisionTimes(plan(.swung, beatTimes: beats(4), anchor: nil)), [4, 10, 16])
    }

    func testTheOtherCountsAreUnchanged() {
        for subdivision in [CountSubdivision.quarter, .triplet, .sixteenth] {
            let result = plan(subdivision, beatTimes: beats(9), anchor: 0)
            XCTAssertEqual(result.times.count, 8 * subdivision.perBeat + 1, subdivision.rawValue)
            XCTAssertEqual(result, plan(subdivision, beatTimes: beats(9), anchor: 0, phrasing: .everyBeat))
            XCTAssertEqual(subdivision.label(.pairs), subdivision.label(.everyBeat))
        }
    }

    // MARK: - Click and lane together

    /// A song's lane against its click: anchors on every beat, before and
    /// after the 1, plus taps loose enough to fall nearer an "&".
    func testLaneMatchesTheClickWhereverTheOneIs() {
        let song = (0..<24).map { 0.3 + Double($0) * 0.5 }
        let anchors: [Double?] = [nil] + song.map { $0 } + song.dropLast().map { $0 + 0.2 }
        for subdivision in CountSubdivision.allCases {
            for phrasing in [CountPhrasing.pairs, .everyBeat] {
                for anchor in anchors {
                    let clicks = plan(subdivision, beatTimes: song, anchor: anchor, phrasing: phrasing).times
                    for time in stride(from: 0.07, through: 12, by: 1.13) {
                        let window = (time - 0.6)...(time + 2.4)
                        let marks = CountLaneGeometry.marks(
                            beatTimes: song,
                            in: window,
                            subdivision: subdivision,
                            anchorIndex: anchor.flatMap { BeatGrid.nearestBeatIndex(to: $0, in: song) },
                            countLength: 8,
                            phrasing: phrasing
                        ).map(\.time)
                        let expected = clicks.filter(window.contains)
                        let place = "\(subdivision.rawValue), 1 at \(String(describing: anchor)), window \(window)"
                        XCTAssertEqual(marks.count, expected.count, place)
                        for (mark, click) in zip(marks, expected) {
                            XCTAssertEqual(mark, click, accuracy: 1e-9, place)
                        }
                    }
                }
            }
        }
    }

    func testLaneLeavesTheSeamEmpty() {
        // Counts 7, 8, 1, 2.
        let marks = CountLaneGeometry.marks(
            beatTimes: beats(4), in: 0...18, subdivision: .eighth, anchorIndex: 2, countLength: 8
        )
        XCTAssertEqual(marks, [
            CountLaneMark(time: 0, kind: .beat(count: 7)),
            CountLaneMark(time: 3, kind: .subdivision(slot: 1)),
            CountLaneMark(time: 6, kind: .beat(count: 8)),
            CountLaneMark(time: 12, kind: .beat(count: 1)),
            CountLaneMark(time: 15, kind: .subdivision(slot: 1)),
            CountLaneMark(time: 18, kind: .beat(count: 2))
        ])
    }

    // MARK: - Songs, drills and labels

    func testASongIsCountedInPairsOnceItsOneIsKnown() {
        XCTAssertEqual(CountPhrasing.forSong(hasOne: true, drill: nil), .pairs)
        XCTAssertEqual(CountPhrasing.forSong(hasOne: false, drill: nil), .everyBeat)
    }

    func testDrillsThatHideTheCountDontHintAtIt() {
        XCTAssertEqual(CountPhrasing.forSong(hasOne: true, drill: .findTheOne), .everyBeat)
        XCTAssertEqual(CountPhrasing.forSong(hasOne: true, drill: .countItOut), .everyBeat)
        XCTAssertEqual(CountPhrasing.forSong(hasOne: true, drill: .tapTheBeat), .pairs)
        XCTAssertEqual(CountPhrasing.forSong(hasOne: true, drill: .phraseCatcher), .pairs)
    }

    func testLabelsOnlyPromisePairsWhenThereAreSome() {
        XCTAssertEqual(CountSubdivision.eighth.label(.pairs), "1 & 2  3 & 4")
        XCTAssertEqual(CountSubdivision.swung.label(.pairs), "1 & a 2  3 & a 4")
        XCTAssertEqual(CountSubdivision.eighth.label(.everyBeat), "1 & 2 &")
        XCTAssertEqual(CountSubdivision.swung.label(.everyBeat), "1 (&) a 2")
    }

    func testSavedCountsKeepTheirNames() {
        XCTAssertEqual(
            CountSubdivision.allCases.map(\.rawValue),
            ["quarter", "eighth", "swung", "triplet", "sixteenth"]
        )
    }
}
