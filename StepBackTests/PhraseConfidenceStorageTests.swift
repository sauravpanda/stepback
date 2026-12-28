import AVFoundation
@testable import StepBack
import SwiftData
import XCTest

/// The score's life on a clip: saved with the anchor it describes, and gone
/// the moment that anchor is no longer the detector's.
@MainActor
final class PhraseConfidenceStorageTests: XCTestCase {

    private var container: ModelContainer!
    private var context: ModelContext { container.mainContext }
    private var audioURL: URL!

    override func setUp() async throws {
        let schema = Schema(versionedSchema: SchemaV6.self)
        container = try ModelContainer(
            for: schema,
            configurations: ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        )
        audioURL = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).caf")
        try write(SyntheticAudio.phrasedTrack(bpm: 120, phrases: 4, phraseOffset: 12), to: audioURL)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: audioURL)
        container = nil
    }

    private func write(_ samples: [Float], to url: URL) throws {
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: SyntheticAudio.sampleRate, channels: 1))
        let buffer = try XCTUnwrap(
            AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count))
        )
        buffer.frameLength = buffer.frameCapacity
        let channel = try XCTUnwrap(buffer.floatChannelData)[0]
        for (index, sample) in samples.enumerated() { channel[index] = sample }
        try AVAudioFile(forWriting: url, settings: format.settings).write(from: buffer)
    }

    private func makePlayer() -> PracticePlayerViewModel {
        PracticePlayerViewModel(
            assetIdentifier: "",
            player: AVPlayer(playerItem: AVPlayerItem(asset: AVURLAsset(url: audioURL)))
        )
    }

    private func save() { try? context.save() }

    private func storedScore() throws -> Double? {
        try ModelContext(container).fetch(FetchDescriptor<DanceClip>()).first?.phraseConfidence
    }

    func testDetectingSavesTheScoreAndMovingTheOneClearsIt() async throws {
        let clip = DanceClip(title: "Clear", assetIdentifier: "")
        context.insert(clip)
        let player = makePlayer()

        await player.detectBeats(for: clip, onSave: save)
        XCTAssertNil(player.analysisError)
        XCTAssertEqual(PhraseConfidence(score: try storedScore()), .sure)

        player.tapOnBeatOne(for: clip, onSave: save)
        XCTAssertEqual(PhraseConfidence(score: try storedScore()), .notChecked)

        await player.redetectBeats(for: clip, onSave: save)
        XCTAssertEqual(PhraseConfidence(score: try storedScore()), .sure)

        player.rescaleBeats(for: clip, factor: 2, onSave: save)
        XCTAssertEqual(PhraseConfidence(score: try storedScore()), .notChecked)
    }

    func testAnAnchorSetByHandIsNotGivenTheDetectorsScore() async {
        let clip = DanceClip(title: "By hand", assetIdentifier: "")
        clip.firstDownbeatSeconds = 3
        context.insert(clip)

        await makePlayer().detectBeats(for: clip, onSave: save)
        XCTAssertEqual(clip.firstDownbeatSeconds, 3)
        XCTAssertNil(clip.phraseConfidence)
    }
}
