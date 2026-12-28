import AVFoundation
import Observation
import SwiftData
import UIKit

/// Runs the beat detector over many clips, one at a time, and saves each as
/// it finishes. Behind "Check all my clips" in the Listen tab.
///
/// Only the detector's own work leaves the main actor; clips are read and
/// written here, on the context the rest of the app uses, so a save can't
/// conflict with an edit. One clip's audio is in memory at a time.
@MainActor
@Observable
final class BeatChecker {

    struct Options: Equatable {
        /// Replaces grids noted as `.different`. Only after the user said so.
        var replacesDifferent = false
        var allowsDownload = false
    }

    struct Progress: Equatable {
        var done = 0
        let total: Int
        var title = ""
        var isStopping = false
    }

    typealias Load = @Sendable (ClipAudioSource, _ allowsDownload: Bool) async throws -> ClipAudio
    typealias Analyze = @Sendable (AVAsset) async throws -> BeatAnalysis

    /// One for the app, so a check outlives whichever screen started it.
    static let shared = BeatChecker()

    /// Nil when nothing is running.
    private(set) var progress: Progress?
    private(set) var log: BeatCheckLog

    @ObservationIgnored private let load: Load
    @ObservationIgnored private let analyze: Analyze
    @ObservationIgnored private let isInBackground: @MainActor () -> Bool
    @ObservationIgnored private var task: Task<Void, Never>?

    init(
        log: BeatCheckLog = BeatCheckLog(),
        load: @escaping Load = { try await ClipAudioLoader.load($0, allowsDownload: $1) },
        analyze: @escaping Analyze = { try await BeatDetector.analyze(asset: $0) },
        isInBackground: @escaping @MainActor () -> Bool = { UIApplication.shared.applicationState == .background }
    ) {
        self.log = log
        self.load = load
        self.analyze = analyze
        self.isInBackground = isInBackground
    }

    var isRunning: Bool { progress != nil }

    /// Starts on `clips`; does nothing if a check is already running.
    @discardableResult
    func start(_ clips: [DanceClip], options: Options = Options()) -> Task<Void, Never>? {
        guard !isRunning, !clips.isEmpty else { return nil }
        progress = Progress(total: clips.count)
        let task = Task(priority: .utility) {
            await run(clips, options: options)
            progress = nil
            self.task = nil
        }
        self.task = task
        return task
    }

    /// Stops after the clip being worked on, which is still saved. A
    /// download is abandoned at once.
    func cancel() {
        guard isRunning else { return }
        progress?.isStopping = true
        task?.cancel()
    }

    // MARK: - The queue

    private func run(_ clips: [DanceClip], options: Options) async {
        for clip in clips {
            await waitForForeground()
            guard !Task.isCancelled else { return }
            // Deleted, or scored by opening it, since the check began.
            if !clip.isGone, clip.phraseStanding == .notChecked {
                progress?.title = clip.title
                guard await check(clip, options: options) else { return }
            }
            progress?.done += 1
        }
    }

    /// Returns false when the check was stopped before the clip was done.
    private func check(_ clip: DanceClip, options: Options) async -> Bool {
        if clip.hasBeatAnalysis, BeatGridMatch.isTapped(anchor: clip.firstDownbeatSeconds, beatTimes: clip.beatTimes) {
            log.set(.setByHand, for: clip)
            return true
        }
        let before = clip.beatCheckSignature
        do {
            let audio = try await loadAndAnalyze(clip, options: options)
            // Edited or deleted while the detector was working: that wins.
            guard !clip.isGone, clip.beatCheckSignature == before else { return true }
            if let healed = audio.healedIdentifier { clip.assetIdentifier = healed }
            let note = store(audio.analysis, on: clip, options: options)
            try? clip.modelContext?.save()
            log.set(note, for: clip)
        } catch is CancellationError {
            return false
        } catch {
            guard !clip.isGone else { return true }
            // Keep "different" on a clip whose replacement couldn't be made:
            // the question about it still stands.
            if options.replacesDifferent { return true }
            log.set(Self.note(for: error), for: clip)
        }
        return true
    }

    private func loadAndAnalyze(
        _ clip: DanceClip,
        options: Options
    ) async throws -> (analysis: BeatAnalysis, healedIdentifier: String?) {
        let source = ClipAudioSource(clip: clip)
        var attemptsLeft = 3
        while true {
            attemptsLeft -= 1
            let wentToBackground = BackgroundWatch()
            do {
                let audio = try await load(source, options.allowsDownload)
                return (try await analyze(audio.asset), audio.healedIdentifier)
            } catch where wentToBackground.happened && attemptsLeft > 0 && !(error is CancellationError) {
                // iOS cuts off decoding when the app leaves the screen.
                // That says nothing about the clip, so try it again.
                await waitForForeground()
                try Task.checkCancellation()
            }
        }
    }

    /// Saves what the detector found, unless that would change a grid the
    /// clip already has. Returns why there is still no score, if there isn't.
    private func store(_ analysis: BeatAnalysis, on clip: DanceClip, options: Options) -> BeatCheckNote? {
        guard !analysis.beatTimes.isEmpty, analysis.downbeatSeconds != nil else { return .noBeat }
        guard clip.hasBeatAnalysis else {
            clip.applyBeatAnalysis(analysis)
            // A 1 placed before there were any beats is kept.
            return clip.phraseStanding == .notChecked ? .setByHand : nil
        }
        switch BeatGridMatch(beatTimes: clip.beatTimes, anchor: clip.firstDownbeatSeconds, analysis: analysis) {
        case .same:
            // The stored numbers stay as they are; only the score is new.
            clip.firstDownbeatSeconds = clip.firstDownbeatSeconds ?? analysis.downbeatSeconds
            clip.phraseConfidence = analysis.phraseConfidence
            return nil
        case .movedOne:
            return .setByHand
        case .differentBeats:
            guard options.replacesDifferent else { return .different }
            clip.firstDownbeatSeconds = nil
            clip.applyBeatAnalysis(analysis)
            return nil
        }
    }

    private static func note(for error: Error) -> BeatCheckNote {
        switch error {
        case ClipAudioError.missing: .missing
        case ClipAudioError.inCloud: .inCloud
        case ClipAudioError.noAccess: .noAccess
        case BeatDetectorError.noAudioTrack: .noSound
        default: .failed
        }
    }

    private func waitForForeground() async {
        while isInBackground(), !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(500))
        }
    }
}

/// Notices the app leaving the screen for as long as it's held.
@MainActor
private final class BackgroundWatch {
    private(set) var happened = false
    private nonisolated(unsafe) var observer: NSObjectProtocol?

    init() {
        observer = NotificationCenter.default.addObserver(
            forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main
        ) { [weak self] _ in
            // queue: .main → safe to assume MainActor.
            MainActor.assumeIsolated { self?.happened = true }
        }
    }

    deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
    }
}
