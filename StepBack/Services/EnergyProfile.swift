import AVFoundation
import Foundation

/// How loud a clip is, and how much its sound is changing, across its
/// length: the picture behind the Listen scrubber.
///
/// Sampled on a fixed clock rather than on the detected beats. That keeps
/// it independent evidence — someone who can't yet hear a phrase change can
/// see whether the phrase marks sit on one, even when the grid is wrong.
struct EnergyProfile: Codable, Equatable {

    /// Seconds each slot covers.
    static let slotSeconds: Double = 0.5
    /// Slots either side of a moment that the change measure compares: four
    /// seconds each way, about the 8-count `PhraseAnchor` uses.
    static let changeHalfWidth = 8
    /// Non-overlapping windows. A picture needs far less time resolution
    /// than beat tracking, and this costs a quarter as much.
    static let hopSize = BeatDetector.windowSize

    /// Loudness per slot, 0...1 between the clip's quietest and loudest.
    let energy: [Float]
    /// Sound change per slot, 0 except where the music turns a corner; 1 at
    /// the clip's biggest change.
    let change: [Float]

    /// One bar of the drawn strip.
    struct Bar: Equatable {
        let energy: Float
        let change: Float

        /// Steps of brightness the change is drawn in.
        static let changeLevels = 5

        /// 0 for a bar that stays dark, up to `changeLevels` for the
        /// clip's biggest change.
        var changeLevel: Int {
            Int((change * Float(Self.changeLevels)).rounded())
        }
    }

    // MARK: - Computing

    static func compute(asset: AVAsset) async throws -> EnergyProfile {
        let samples = try await BeatDetector.extractMonoFloatSamples(from: asset)
        try Task.checkCancellation()
        return compute(samples: samples, sampleRate: BeatDetector.sampleRate)
    }

    static func compute(samples: [Float], sampleRate: Double) -> EnergyProfile {
        let spectrogram = BeatDetector.computeSpectralFeatures(
            samples: samples,
            windowSize: BeatDetector.windowSize,
            hopSize: hopSize,
            lowBandBins: BeatDetector.kickBins,
            bandBins: BeatDetector.structureBandBins(sampleRate: sampleRate, windowSize: BeatDetector.windowSize)
        ).bands
        let slots = Int((Double(samples.count) / sampleRate / slotSeconds).rounded(.up))
        guard spectrogram.frameCount > 0, slots > 0 else { return EnergyProfile(energy: [], change: []) }

        let levels = PhraseAnchor.beatFeatures(
            spectrogram: spectrogram,
            beatTimes: (0..<slots).map { Double($0) * slotSeconds },
            hopSeconds: Double(hopSize) / sampleRate
        )
        let changes = PhraseAnchor.peaks(in: PhraseAnchor.novelty(features: levels, halfWidth: changeHalfWidth))
        return EnergyProfile(
            energy: loudness(of: levels),
            change: scaledChanges(changes)
        )
    }

    /// Mean level of each slot, stretched to fill 0...1.
    private static func loudness(of levels: [[Float]]) -> [Float] {
        let means = levels.map { $0.reduce(0, +) / Float(max(1, $0.count)) }
        guard let low = means.min(), let high = means.max(), high - low > 0.5 else {
            return means.map { _ in 0.5 }
        }
        return means.map { ($0 - low) / (high - low) }
    }

    /// Changes relative to the clip's biggest. When even that is slight the
    /// whole curve stays dim: a steady track must not be drawn as eventful.
    private static func scaledChanges(_ changes: [Double]) -> [Float] {
        let noticeable = 6.0
        let ceiling = max(noticeable, changes.max() ?? 0)
        return changes.map { Float($0 / ceiling) }
    }

    // MARK: - Drawing

    /// The profile resampled to `count` bars spanning `duration` seconds.
    /// Loudness is averaged; change keeps its peak, so a phrase change can't
    /// be averaged out of sight.
    ///
    /// Bars are placed by time, not by stretching the profile to fit: a
    /// video often outlasts its sound, and a stretched strip would slide
    /// steadily out of line with the phrase marks. Past the end is silence.
    func bars(_ count: Int, duration: Double) -> [Bar] {
        guard count > 0, duration > 0, !energy.isEmpty, energy.count == change.count else { return [] }
        let slotsPerBar = duration / Self.slotSeconds / Double(count)
        return (0..<count).map { bar in
            let lower = Int(Double(bar) * slotsPerBar)
            guard lower < energy.count else { return Bar(energy: 0, change: 0) }
            let upper = min(energy.count, max(lower + 1, Int(Double(bar + 1) * slotsPerBar)))
            let slice = energy[lower..<upper]
            return Bar(
                energy: slice.reduce(0, +) / Float(slice.count),
                change: change[lower..<upper].max() ?? 0
            )
        }
    }
}

// MARK: - Cache

/// Keeps computed profiles in Caches, where iOS may delete them at will:
/// each is a few kilobytes and a second or two of work to rebuild.
struct EnergyProfileCache {

    var directory: URL = .cachesDirectory.appending(path: "EnergyProfiles", directoryHint: .isDirectory)

    /// Trimming a clip swaps its audio, so the trimmed file is part of the
    /// name. Bump the version when `EnergyProfile.compute` changes.
    static func key(clipID: UUID, trimmedFileName: String?) -> String {
        let source = trimmedFileName.map { "-" + $0.replacingOccurrences(of: "/", with: "_") } ?? ""
        return "v1-\(clipID.uuidString)\(source)"
    }

    static func key(for clip: DanceClip) -> String {
        key(clipID: clip.id, trimmedFileName: clip.trimmedFileName)
    }

    /// The cached profile, or a freshly computed one. Nil when the clip has
    /// no readable audio, which only costs the scrubber its backdrop.
    func profile(key: String, asset: AVAsset) async -> EnergyProfile? {
        if let cached = read(key: key) { return cached }
        guard let profile = try? await EnergyProfile.compute(asset: asset) else { return nil }
        write(profile, key: key)
        return profile
    }

    func read(key: String) -> EnergyProfile? {
        guard let data = try? Data(contentsOf: url(for: key)) else { return nil }
        return try? JSONDecoder().decode(EnergyProfile.self, from: data)
    }

    func write(_ profile: EnergyProfile, key: String) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? JSONEncoder().encode(profile).write(to: url(for: key), options: .atomic)
    }

    private func url(for key: String) -> URL {
        directory.appending(path: key + ".json", directoryHint: .notDirectory)
    }
}
