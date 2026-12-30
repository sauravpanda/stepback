@testable import StepBack
import XCTest

final class MetronomeLoopTests: XCTestCase {

    private let sampleRate = 44_100.0

    /// Loudness of the 20ms starting at `seconds` — enough to catch a click
    /// that begins there, short enough not to reach the next one.
    private func energy(_ samples: [Float], at seconds: Double) -> Float {
        let start = Int(seconds * sampleRate)
        let end = min(samples.count, start + Int(0.02 * sampleRate))
        guard start < end else { return 0 }
        return samples[start..<end].reduce(0) { $0 + abs($1) }
    }

    // MARK: - samples

    func testLoopIsExactlyTheRequestedBeats() {
        let samples = MetronomeLoop.samples(
            bpm: 120, subdivision: .quarter, beatsPerLoop: 8, sampleRate: sampleRate, gain: 0.9
        )
        XCTAssertEqual(samples.count, 176_400)
    }

    func testSwungLoopClicksTheLateAOnlyInsideEachPair() {
        // 60 BPM: a one-second beat, so an "a" sits 2/3s into its beat and
        // the silent "&" at 1/3s.
        let samples = MetronomeLoop.samples(
            bpm: 60, subdivision: .swung, beatsPerLoop: 8, sampleRate: sampleRate, gain: 0.9
        )
        for beat in 0..<8 {
            let start = Double(beat)
            XCTAssertGreaterThan(energy(samples, at: start), 0, "expected a click on \(beat + 1)")
            XCTAssertEqual(energy(samples, at: start + 1.0 / 3.0), 0, "the & after \(beat + 1) is silent")
            let late = energy(samples, at: start + 2.0 / 3.0)
            if beat.isMultiple(of: 2) {
                XCTAssertGreaterThan(late, 0, "expected an a after \(beat + 1)")
            } else {
                XCTAssertEqual(late, 0, "nothing falls between \(beat + 1) and the next pair")
            }
        }
    }

    func testEighthLoopClicksTheAndOnlyInsideEachPair() {
        let samples = MetronomeLoop.samples(
            bpm: 60, subdivision: .eighth, beatsPerLoop: 8, sampleRate: sampleRate, gain: 0.9
        )
        for beat in 0..<8 {
            XCTAssertGreaterThan(energy(samples, at: Double(beat)), 0, "expected a click on \(beat + 1)")
            let half = energy(samples, at: Double(beat) + 0.5)
            if beat.isMultiple(of: 2) {
                XCTAssertGreaterThan(half, 0, "expected an & after \(beat + 1)")
            } else {
                XCTAssertEqual(half, 0, "nothing falls between \(beat + 1) and the next pair")
            }
        }
    }

    func testLoopIsEmptyForNonsenseInput() {
        XCTAssertTrue(
            MetronomeLoop.samples(bpm: 0, subdivision: .swung, beatsPerLoop: 8, sampleRate: sampleRate, gain: 1).isEmpty
        )
        XCTAssertTrue(
            MetronomeLoop.samples(bpm: 100, subdivision: .swung, beatsPerLoop: 0, sampleRate: sampleRate, gain: 1).isEmpty
        )
    }

    // MARK: - Click and lane together

    /// What the ear gets from an endlessly repeated loop, against what the
    /// lane draws, for windows starting all over it and across the seam.
    func testLaneShowsExactlyWhatTheLoopClicks() {
        let period = 0.6
        for subdivision in CountSubdivision.allCases {
            let plan = PhraseGrid.clickPlan(
                beatTimes: (0...8).map { Double($0) * period },
                subdivision: subdivision,
                anchor: 0,
                beatsPerMeasure: 8
            )
            // The closing beat is the next pass's 1.
            let onePass = plan.times.dropLast()
            let heard = (0..<4).flatMap { pass in onePass.map { $0 + Double(pass * 8) * period } }

            for elapsed in stride(from: 0.05, through: 12, by: 0.17) {
                let window = (elapsed - 0.6)...(elapsed + 2.4)
                let lane = MetronomeLoop.beats(around: elapsed, period: period, window: -0.6...2.4, countLength: 8)
                let drawn = CountLaneGeometry.marks(
                    beatTimes: lane.times,
                    in: window,
                    subdivision: subdivision,
                    anchorIndex: lane.anchorIndex,
                    countLength: 8
                ).map(\.time)
                let expected = heard.filter(window.contains)
                XCTAssertEqual(drawn.count, expected.count, "\(subdivision.rawValue) at \(elapsed)s")
                for (mark, click) in zip(drawn, expected) {
                    XCTAssertEqual(mark, click, accuracy: 1e-9, "\(subdivision.rawValue) at \(elapsed)s")
                }
            }
        }
    }

    // MARK: - Timeline

    func testHeardMovesBetweenRendersAndAllowsForLatency() {
        // 10ms after a render that reached 2s, through a 30ms output path.
        XCTAssertEqual(MetronomeLoop.heard(rendered: 2, age: 0.01, latency: 0.03), 1.98, accuracy: 1e-9)
        // Rendered but not yet due at the hardware.
        XCTAssertEqual(MetronomeLoop.heard(rendered: 2, age: -0.02, latency: 0), 1.98, accuracy: 1e-9)
        XCTAssertEqual(MetronomeLoop.heard(rendered: 0, age: 0, latency: 0.2), 0, "nothing is heard before it starts")
    }

    func testBeatIndexCountsWholeBeats() {
        XCTAssertEqual(MetronomeLoop.beatIndex(at: 0, period: 0.5), 0)
        XCTAssertEqual(MetronomeLoop.beatIndex(at: 0.49, period: 0.5), 0)
        XCTAssertEqual(MetronomeLoop.beatIndex(at: 3.6, period: 0.5), 7)
        XCTAssertEqual(MetronomeLoop.beatIndex(at: -1, period: 0.5), 0)
    }

    func testLaneBeatsCoverTheWindowWithAMarginEitherSide() throws {
        let beats = MetronomeLoop.beats(around: 2.2, period: 0.5, window: -0.6...2.4, countLength: 8)
        XCTAssertLessThanOrEqual(try XCTUnwrap(beats.times.first), 2.2 - 0.6 - 0.5)
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(beats.times.last), 2.2 + 2.4)
    }

    func testLaneAnchorLandsOnAMultipleOfTheEight() {
        for elapsed in stride(from: 0.0, through: 12, by: 0.37) {
            let beats = MetronomeLoop.beats(around: elapsed, period: 0.5, window: -0.6...2.4, countLength: 8)
            let anchorTime = beats.times[beats.anchorIndex]
            let beatNumber = Int((anchorTime / 0.5).rounded())
            XCTAssertEqual(beatNumber % 8, 0, "at \(elapsed)s the lane's 1 must be a loop start")
        }
    }

    func testLaneStartsAtZeroBeforePlayback() {
        let beats = MetronomeLoop.beats(around: 0, period: 0.5, window: -0.6...2.4, countLength: 8)
        XCTAssertEqual(beats.times.first, 0)
        XCTAssertEqual(beats.anchorIndex, 0)
    }
}
