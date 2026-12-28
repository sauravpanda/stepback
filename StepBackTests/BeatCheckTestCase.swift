import AVFoundation
@testable import StepBack
import SwiftData
import XCTest

/// Setup for the "Check all my clips" tests. The video lookup and the
/// detector are stand-ins; a clip's `assetIdentifier` says how its video
/// behaves.
@MainActor
class BeatCheckTestCase: XCTestCase {

    /// What the stand-in detector finds in every clip.
    static let found = BeatAnalysis(
        bpm: 120,
        beatTimes: (0..<64).map { 0.25 + Double($0) * 0.5 },
        downbeatSeconds: 2.25,
        phraseConfidence: 0.9
    )

    /// Records the order of work, and lets a test hold the detector.
    actor Script {
        private(set) var loaded: [String] = []
        private(set) var downloadsAllowed: [Bool] = []
        private(set) var active = 0
        private(set) var mostActive = 0
        private var gate: CheckedContinuation<Void, Never>?
        private var heldName: String?
        private var failures: [String: Int] = [:]

        func hold(_ name: String) { heldName = name }
        func failOnce(_ name: String) { failures[name] = 1 }

        func release() {
            gate?.resume()
            gate = nil
        }

        var isHolding: Bool { gate != nil }

        func load(_ name: String, allowsDownload: Bool) throws {
            loaded.append(name)
            downloadsAllowed.append(allowsDownload)
            switch name {
            case "missing": throw ClipAudioError.missing
            case "icloud" where !allowsDownload: throw ClipAudioError.inCloud
            default: break
            }
        }

        func analyze(_ name: String) async throws -> BeatAnalysis {
            active += 1
            mostActive = max(mostActive, active)
            defer { active -= 1 }
            if name == heldName { await withCheckedContinuation { gate = $0 } }
            if let left = failures[name], left > 0 {
                failures[name] = left - 1
                throw BeatDetectorError.audioExtractionFailed
            }
            switch name {
            case "silent": throw BeatDetectorError.noAudioTrack
            case "broken": throw BeatDetectorError.audioExtractionFailed
            case "beatless": return BeatAnalysis(bpm: 0, beatTimes: [])
            default: return BeatCheckTestCase.found
            }
        }
    }

    private(set) var container: ModelContainer!
    private(set) var logURL: URL!
    private(set) var script = Script()

    override func setUp() async throws {
        let schema = Schema(versionedSchema: SchemaV6.self)
        container = try ModelContainer(
            for: schema,
            configurations: ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        )
        logURL = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).json")
        script = Script()
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: logURL)
        container = nil
    }

    func makeChecker() -> BeatChecker {
        let script = script
        return BeatChecker(
            log: BeatCheckLog(url: logURL),
            load: { source, allowsDownload in
                try await script.load(source.assetIdentifier, allowsDownload: allowsDownload)
                return ClipAudio(asset: AVURLAsset(url: URL(filePath: "/" + source.assetIdentifier)))
            },
            analyze: { asset in
                try await script.analyze((asset as? AVURLAsset)?.url.lastPathComponent ?? "")
            },
            isInBackground: { false }
        )
    }

    func addClip(_ name: String, anchor: Double? = nil, beatTimes: [Double]? = nil) -> DanceClip {
        let clip = DanceClip(title: name, assetIdentifier: name)
        clip.firstDownbeatSeconds = anchor
        if let beatTimes {
            clip.bpm = 120
            clip.setBeatTimes(beatTimes)
        }
        container.mainContext.insert(clip)
        return clip
    }

    func stored(_ clip: DanceClip) throws -> DanceClip? {
        let id = clip.id
        return try ModelContext(container)
            .fetch(FetchDescriptor<DanceClip>(predicate: #Predicate { $0.id == id })).first
    }

    func waitUntilHolding() async throws {
        for _ in 0..<500 {
            if await script.isHolding { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("The detector was never reached")
    }
}
