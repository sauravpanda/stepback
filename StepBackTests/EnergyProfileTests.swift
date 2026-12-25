@testable import StepBack
import XCTest

final class EnergyProfileTests: XCTestCase {

    private let rate = SyntheticAudio.sampleRate

    /// Half-second slot holding `seconds`.
    private func slot(_ seconds: Double) -> Int {
        Int(seconds / EnergyProfile.slotSeconds)
    }

    func testCoversTheWholeClip() {
        let profile = EnergyProfile.compute(samples: SyntheticAudio.clickTrack(bpm: 120, duration: 30), sampleRate: rate)
        XCTAssertEqual(profile.energy.count, 60)
        XCTAssertEqual(profile.change.count, 60)
        XCTAssertTrue(profile.energy.allSatisfy { (0...1).contains($0) })
        XCTAssertTrue(profile.change.allSatisfy { (0...1).contains($0) })
    }

    func testLightsUpAtPhraseChanges() {
        // 120 BPM, phrases from beat 32: changes at 16 s, 32 s and 48 s.
        let samples = SyntheticAudio.phrasedTrack(bpm: 120, phrases: 3, phraseOffset: 32)
        let profile = EnergyProfile.compute(samples: samples, sampleRate: rate)
        let brightest = profile.change.indices.sorted { profile.change[$0] > profile.change[$1] }.prefix(3).sorted()
        XCTAssertEqual(brightest.count, 3)
        for (found, expected) in zip(brightest, [16.0, 32, 48]) {
            XCTAssertLessThanOrEqual(abs(found - slot(expected)), 1)
        }
    }

    func testASteadyTrackStaysDim() {
        let profile = EnergyProfile.compute(samples: SyntheticAudio.clickTrack(bpm: 120, duration: 40), sampleRate: rate)
        XCTAssertLessThan(profile.change.max() ?? 0, 0.5)
    }

    func testLouderPartsReadHigher() {
        var samples = [Float](repeating: 0, count: Int(20 * rate))
        SyntheticAudio.addTone(&samples, start: 0, frequency: 440, length: 10, amplitude: 0.01)
        SyntheticAudio.addTone(&samples, start: Int(10 * rate), frequency: 440, length: 10, amplitude: 0.5)
        let profile = EnergyProfile.compute(samples: samples, sampleRate: rate)
        XCTAssertGreaterThan(profile.energy[slot(15)], profile.energy[slot(5)])
    }

    func testNoAudioGivesAnEmptyProfile() {
        let profile = EnergyProfile.compute(samples: [], sampleRate: rate)
        XCTAssertEqual(profile, EnergyProfile(energy: [], change: []))
        XCTAssertEqual(profile.bars(10, duration: 5), [])
    }

    // MARK: - Bars

    func testBarsAverageEnergyButKeepTheBiggestChange() {
        let profile = EnergyProfile(energy: [0, 1, 0.5, 0.5], change: [0, 0.9, 0, 0])
        XCTAssertEqual(profile.bars(2, duration: 2), [.init(energy: 0.5, change: 0.9), .init(energy: 0.5, change: 0)])
    }

    func testBarsStretchAShortProfile() {
        let bars = EnergyProfile(energy: [0, 1], change: [0, 0]).bars(4, duration: 1)
        XCTAssertEqual(bars.map(\.energy), [0, 0, 1, 1])
    }

    func testBarsKeepTimeWhenTheVideoOutlastsTheSound() {
        // Ten seconds of sound with a change at 5 s, under a 20 s video: the
        // change belongs a quarter of the way along, not halfway.
        var change = [Float](repeating: 0, count: 20)
        change[10] = 1
        let profile = EnergyProfile(energy: [Float](repeating: 0.5, count: 20), change: change)
        let bars = profile.bars(40, duration: 20)
        XCTAssertEqual(bars.firstIndex { $0.change > 0 }, 10)
        XCTAssertTrue(bars[20...].allSatisfy { $0 == .init(energy: 0, change: 0) })
    }

    func testChangeLevelsSpanDarkToBrightest() {
        let levels = [Float(0), 0.05, 0.2, 0.6, 1].map { EnergyProfile.Bar(energy: 0, change: $0).changeLevel }
        XCTAssertEqual(levels, [0, 0, 1, 3, EnergyProfile.Bar.changeLevels])
    }

    // MARK: - Cache

    func testCacheRoundTripsAndMissesCleanly() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let cache = EnergyProfileCache(directory: directory)
        let profile = EnergyProfile(energy: [0.1, 0.9], change: [0, 1])
        XCTAssertNil(cache.read(key: "clip"))
        cache.write(profile, key: "clip")
        XCTAssertEqual(cache.read(key: "clip"), profile)
    }

    func testTrimmingAClipChangesItsKey() {
        let clipID = UUID()
        let whole = EnergyProfileCache.key(clipID: clipID, trimmedFileName: nil)
        let trimmed = EnergyProfileCache.key(clipID: clipID, trimmedFileName: "a/b.mov")
        XCTAssertNotEqual(whole, trimmed)
        XCTAssertFalse(trimmed.contains("/"))
    }
}
