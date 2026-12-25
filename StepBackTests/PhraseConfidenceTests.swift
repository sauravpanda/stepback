@testable import StepBack
import XCTest

final class PhraseConfidenceTests: XCTestCase {

    // MARK: - Levels

    func testLevelsFollowTheThresholds() {
        XCTAssertEqual(PhraseConfidence(score: 1), .sure)
        XCTAssertEqual(PhraseConfidence(score: 0.85), .sure)
        XCTAssertEqual(PhraseConfidence(score: 0.84), .fairlySure)
        XCTAssertEqual(PhraseConfidence(score: 0.6), .fairlySure)
        XCTAssertEqual(PhraseConfidence(score: 0.59), .unsure)
        XCTAssertEqual(PhraseConfidence(score: 0), .unsure)
    }

    func testAMissingScoreIsNotALowOne() {
        XCTAssertEqual(PhraseConfidence(score: nil), .notChecked)
        XCTAssertEqual(PhraseConfidence(score: .nan), .notChecked)
    }

    // MARK: - Score

    /// 128 beats of silence with changes of the given sizes.
    private func score(_ changes: [Int: Double], anchor: Int = 12) -> Double {
        var peaks = [Double](repeating: 0, count: 128)
        for (beat, size) in changes { peaks[beat] = size }
        return PhraseConfidence.score(peaks: peaks, anchor: anchor, phraseLength: 32)
    }

    func testRepeatedUncontestedChangesAreSure() {
        XCTAssertEqual(PhraseConfidence(score: score([12: 5, 44: 5, 76: 5, 108: 5])), .sure)
    }

    func testOneLoneChangeIsNeverSure() {
        // The old margin-only number called this a perfect 1.0.
        XCTAssertLessThan(score([44: 20]), PhraseConfidence.sureThreshold)
    }

    func testARivalAnywhereInThePhraseLowersTheScore() {
        let clean = score([12: 5, 44: 5, 76: 5])
        // Beat 15 isn't an 8-count from 12, so the final vote never sees it.
        let contested = score([12: 5, 44: 5, 76: 5, 15: 4, 47: 4, 79: 4])
        XCTAssertLessThan(contested, clean)
        XCTAssertEqual(PhraseConfidence(score: contested), .unsure)
    }

    func testNoEvidenceOrALosingAnchorScoresZero() {
        XCTAssertEqual(score([:]), 0)
        XCTAssertEqual(score([13: 5, 45: 5]), 0)
        XCTAssertEqual(PhraseConfidence.score(peaks: [0, 1, 0], anchor: 1, phraseLength: 32), 0)
    }

    // MARK: - Through the detector

    func testClearSongIsSure() {
        let samples = SyntheticAudio.phrasedTrack(bpm: 120, phrases: 4, phraseOffset: 12)
        let analysis = BeatDetector.analyzeSamples(samples, sampleRate: SyntheticAudio.sampleRate)
        XCTAssertEqual(PhraseConfidence(score: analysis.phraseConfidence), .sure)
    }

    func testChangesEveryEightLeaveThePhraseUnsure() {
        // Every 8-count start is equally a boundary, so the 32 is a guess.
        let samples = SyntheticAudio.phrasedTrack(bpm: 120, phrases: 16, phraseOffset: 4, phraseLength: 8)
        let analysis = BeatDetector.analyzeSamples(samples, sampleRate: SyntheticAudio.sampleRate)
        XCTAssertEqual(PhraseConfidence(score: analysis.phraseConfidence), .unsure)
    }

    func testAClipShorterThanAPhraseIsUnsure() {
        let samples = SyntheticAudio.accentedTrack(bpm: 120, duration: 12, beatsPerMeasure: 4, kickPhase: 0)
        let analysis = BeatDetector.analyzeSamples(samples, sampleRate: SyntheticAudio.sampleRate)
        XCTAssertNotNil(analysis.downbeatSeconds)
        XCTAssertEqual(analysis.phraseConfidence, 0)
    }

    func testNoAnchorMeansNoScore() {
        XCTAssertNil(BeatDetector.analyzeSamples([], sampleRate: SyntheticAudio.sampleRate).phraseConfidence)
    }

    // MARK: - Does the score track the truth?

    /// The claim the badge rests on: across clear, middling and hopeless
    /// songs, the higher the level the more often the anchor is right.
    func testLevelsTrackCorrectnessAcrossAPopulation() {
        let songs = Self.population(perKind: 12)
        var results = [(level: PhraseConfidence, isCorrect: Bool)?](repeating: nil, count: songs.count)
        let lock = NSLock()
        DispatchQueue.concurrentPerform(iterations: songs.count) { index in
            let analysis = BeatDetector.analyzeSamples(songs[index].render(), sampleRate: SyntheticAudio.sampleRate)
            let result = (
                PhraseConfidence(score: analysis.phraseConfidence),
                songs[index].isCorrect(anchorSeconds: analysis.downbeatSeconds)
            )
            lock.withLock { results[index] = result }
        }

        func tally(_ level: PhraseConfidence) -> (count: Int, accuracy: Double) {
            let matching = results.compactMap { $0 }.filter { $0.level == level }
            let correct = matching.filter(\.isCorrect).count
            return (matching.count, matching.isEmpty ? 0 : Double(correct) / Double(matching.count))
        }
        let sure = tally(.sure), fairly = tally(.fairlySure), unsure = tally(.unsure)
        XCTAssertGreaterThanOrEqual(sure.count, 6, "too few to judge")
        XCTAssertGreaterThanOrEqual(unsure.count, 6, "too few to judge")
        XCTAssertGreaterThanOrEqual(sure.accuracy, 0.85)
        XCTAssertGreaterThan(fairly.accuracy, unsure.accuracy)
        XCTAssertLessThan(unsure.accuracy, 0.55)
    }

    /// Clear songs, ones whose sections turn over every 8, noisy rooms, and
    /// songs with no structure at all.
    private static func population(perKind: Int) -> [SyntheticSong] {
        var random = SeededGenerator(state: 2_026)
        return (0..<perKind * 4).map { index in
            var song = SyntheticSong()
            song.seed = random.next()
            song.bpm = random.uniform(85, 125)
            song.beats = Int(random.uniform(90, 170))
            song.phraseOffset = Int(random.uniform(0, 32))
            switch index % 4 {
            case 0:
                song.phraseContrast = 10
            case 1:
                song.phraseContrast = 1
                song.countContrast = 7
                song.kickPhases = [0, 1, 2, 3]
            case 2:
                song.phraseContrast = 5
                song.noise = random.uniform(0.1, 0.5)
                song.strayChanges = 2
            default:
                song.phraseContrast = 0
                song.countContrast = 0
                song.strayChanges = 1
            }
            return song
        }
    }
}
