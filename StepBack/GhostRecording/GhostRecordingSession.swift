import AVFoundation
import Combine
import UIKit

/// What to record over: the clip on screen in Practice, and which part.
struct GhostReference: Identifiable {
    let id = UUID()
    let asset: AVAsset
    let range: CMTimeRange
    let quarterTurns: Int

    /// The A–B loop when there is one, otherwise from the playhead to the
    /// end — or the whole clip when the playhead is nearly there.
    static func range(playhead: Double, duration: Double, loopStart: Double?, loopEnd: Double?) -> CMTimeRange {
        func time(_ seconds: Double) -> CMTime { CMTime(seconds: seconds, preferredTimescale: 600) }
        if let loopStart, let loopEnd, loopEnd - loopStart >= 1 {
            return CMTimeRange(start: time(loopStart), end: time(min(loopEnd, duration)))
        }
        let start = duration - playhead >= 3 ? max(0, playhead) : 0
        return CMTimeRange(start: time(start), end: time(duration))
    }
}

/// Runs one visit to the ghost-recording screen: camera on, countdown,
/// take, review, save.
@MainActor
final class GhostRecordingSession: ObservableObject {

    enum Phase: Equatable {
        case preparing
        case unavailable(GhostFailure)
        case ready
        case countdown(Int)
        case recording
        case finishing
        case review
        case exporting
        case saved
    }

    /// Why a take ended other than by the clip running out.
    enum StopReason: Equatable {
        case user, closed, interrupted, cameraFailed(String), referencePaused, lowSpace
    }

    /// Shortened in tests.
    struct Timing {
        /// How long before the start the camera begins writing, so its first
        /// frame is in the file by the time the clip starts.
        var lead: Double = 1
        var tick: Duration = .milliseconds(100)
    }

    @Published private(set) var phase: Phase = .preparing
    @Published private(set) var elapsed: Double = 0
    @Published private(set) var exportProgress: Double = 0
    /// The camera is taken by something else; recording can't start.
    @Published private(set) var isCameraInterrupted = false
    @Published private(set) var videoSize: CGSize = .zero
    @Published private(set) var settings = GhostSettings()
    @Published var countdownSeconds = 5
    @Published var notice: GhostNotice?

    let reference: GhostReference
    let source: GhostCaptureSource
    let referencePlayer: GhostReferencePlaying
    let previewPlayer = AVPlayer()
    /// Set when the blend can't be played live: one blended frame to judge
    /// opacity and mirroring by. Saving is unaffected.
    @Published private(set) var previewStill: UIImage?
    private(set) var alignment: GhostAlignment?

    private let storage: GhostStorage
    private let saver: GhostVideoSaving
    private let timing: Timing
    private let restoreAudio: () -> Void

    private var take: GhostStorage.Take?
    private var capture: GhostCapture?
    private var preview: GhostComposite?
    private var previewFailure: AnyCancellable?
    private var stillTask: Task<Void, Never>?
    private var stopReason: StopReason?
    private var work: Task<Void, Never>?
    private var isClosed = false

    init(
        reference: GhostReference,
        source: GhostCaptureSource? = nil,
        referencePlayer: GhostReferencePlaying? = nil,
        storage: GhostStorage = GhostStorage(),
        saver: GhostVideoSaving = GhostPhotosSaver(),
        timing: Timing = Timing(),
        restoreAudio: @escaping () -> Void = GhostAudioSession.restore
    ) {
        self.reference = reference
        self.source = source ?? GhostCaptureSourceFactory.make()
        self.referencePlayer = referencePlayer ?? GhostReferencePlayer(asset: reference.asset)
        self.storage = storage
        self.saver = saver
        self.timing = timing
        self.restoreAudio = restoreAudio
        self.source.onEvent = { [weak self] in self?.handle($0) }
    }

    // MARK: - Lifecycle

    /// Turns the camera on. Also "Try Again" after it was unavailable.
    func prepare() async {
        guard !isClosed else { return }
        phase = .preparing
        do {
            guard let track = try await reference.asset.loadTracks(withMediaType: .video).first else {
                throw GhostFailure.referenceUnplayable
            }
            let (natural, transform) = try await track.load(.naturalSize, .preferredTransform)
            videoSize = VideoFrame.orientedSize(naturalSize: natural, preferredTransform: transform)
            try await referencePlayer.prepare(range: reference.range)
            try await source.prepare()
            guard !isClosed else { return source.suspend() }
            isCameraInterrupted = false
            phase = .ready
        } catch {
            guard !isClosed else { return }
            phase = .unavailable(error as? GhostFailure ?? .cameraUnavailable(error.localizedDescription))
        }
    }

    /// First opening only: also sweeps files a crash may have left behind.
    func open() async {
        guard phase == .preparing, take == nil else { return }
        storage.deleteEverything()
        await prepare()
    }

    /// Leaves the screen: stops whatever is running, turns the camera off,
    /// deletes the take and puts the audio session back.
    func close() async {
        guard !isClosed else { return }
        isClosed = true
        stopReason = .closed
        if phase == .exporting { work?.cancel() }
        previewPlayer.pause()
        await work?.value
        referencePlayer.stop()
        source.suspend()
        discardTake()
        restoreAudio()
    }

    // MARK: - Recording

    func startRecording() {
        guard phase == .ready, !isCameraInterrupted, work == nil else { return }
        guard storage.hasRoom(forSeconds: reference.range.duration.seconds) else {
            notice = GhostNotice(.notEnoughSpace)
            return
        }
        stopReason = nil
        elapsed = 0
        phase = .countdown(countdownSeconds)
        work = Task {
            await runTake()
            work = nil
        }
    }

    /// Ends the take, or calls it off during the countdown.
    func stop() {
        requestStop(.user)
    }

    func enterBackground() {
        previewPlayer.pause()
        requestStop(.interrupted)
    }

    func retake() async {
        guard phase == .review || phase == .saved else { return }
        discardTake()
        await prepare()
    }

    private func requestStop(_ reason: StopReason) {
        switch phase {
        case .countdown, .recording:
            if stopReason == nil { stopReason = reason }
        default: break
        }
    }

    private func handle(_ event: GhostCaptureEvent) {
        switch event {
        case .interrupted:
            isCameraInterrupted = true
            requestStop(.interrupted)
        case .resumed:
            isCameraInterrupted = false
        case .failed(let detail):
            requestStop(.cameraFailed(detail))
            if phase == .ready { phase = .unavailable(.cameraUnavailable(detail)) }
        }
    }

    /// One take from countdown to review. A single linear task: every way of
    /// stopping only sets `stopReason`, so start and stop can't interleave.
    private func runTake() async {
        // Lets the file be finished if the app is backgrounded mid-take.
        let background = UIApplication.shared.beginBackgroundTask(withName: "Ghost recording")
        defer { UIApplication.shared.endBackgroundTask(background) }
        do {
            let take = try storage.makeTake()
            self.take = take
            try await referencePlayer.prepare(range: reference.range)
            guard try await countDown(into: take) else {
                await abandonTake()
                if stopReason == .interrupted { notice = GhostNotice(text: "The recording was interrupted before it started.") }
                if case .cameraFailed(let detail) = stopReason { throw GhostFailure.cameraUnavailable(detail) }
                phase = .ready
                return
            }
            phase = .recording
            let anchor = await recordUntilStopped()
            phase = .finishing
            let capture = try await source.stopRecording()
            referencePlayer.stop()
            guard !isClosed else { return }
            guard let anchor, let alignment = GhostAlignment(
                anchor: anchor,
                referenceRange: reference.range,
                captureFirstFrame: capture.firstFrame,
                captureDuration: capture.duration
            ) else { throw GhostFailure.tooShort }
            self.capture = capture
            self.alignment = alignment
            try await showPreview()
            source.suspend()
            notice = earlyStopNotice
            phase = .review
        } catch {
            let reason = stopReason
            await abandonTake()
            guard !isClosed else { return }
            let failure = error as? GhostFailure ?? .captureFailed(error.localizedDescription)
            if case .cameraFailed(let detail) = reason {
                phase = .unavailable(.cameraUnavailable(detail))
            } else if case .cameraUnavailable = failure {
                phase = .unavailable(failure)
            } else {
                notice = GhostNotice(failure)
                phase = .ready
            }
        }
    }

    /// Counts down to a host time fixed up front, starting the camera file
    /// and scheduling the clip shortly before it. False when called off.
    private func countDown(into take: GhostStorage.Take) async throws -> Bool {
        let startTime = Self.hostNow + CMTime(seconds: Double(countdownSeconds), preferredTimescale: 1_000_000)
        var isScheduled = false
        while true {
            if stopReason != nil { return false }
            let remaining = (startTime - Self.hostNow).seconds
            if !isScheduled, remaining <= timing.lead {
                try source.startRecording(to: take.captureURL)
                referencePlayer.start(atHostTime: CMTimeMaximum(startTime, Self.hostNow))
                isScheduled = true
            }
            guard remaining > 0 else { return true }
            let shown = Phase.countdown(Int(remaining.rounded(.up)))
            if phase != shown { phase = shown }
            try await Task.sleep(for: .seconds(min(remaining, 0.05)))
        }
    }

    /// Waits for the clip to run out or `stopReason` to be set. Returns the
    /// latest sight of the clip against the host clock.
    private func recordUntilStopped() async -> GhostReferenceAnchor? {
        var anchor: GhostReferenceAnchor?
        var ticks = 0
        let started = Self.hostNow
        while true {
            try? await Task.sleep(for: timing.tick)
            ticks += 1
            anchor = referencePlayer.anchor ?? anchor
            if let anchor { elapsed = max(0, (anchor.item - reference.range.start).seconds) }
            if stopReason != nil || referencePlayer.hasReachedEnd { return anchor }
            // Unplugging headphones or a call pauses the player by itself.
            let hasSettled = (Self.hostNow - started).seconds > 0.5
            if hasSettled, !referencePlayer.isPlaying {
                stopReason = .referencePaused
                return anchor
            }
            if ticks % 50 == 0, !storage.hasRoom(forSeconds: 0) {
                stopReason = .lowSpace
                return anchor
            }
        }
    }

    private func abandonTake() async {
        referencePlayer.stop()
        await source.cancelRecording()
        discardTake()
    }

    private func discardTake() {
        previewPlayer.pause()
        previewPlayer.replaceCurrentItem(with: nil)
        previewFailure = nil
        stillTask?.cancel()
        previewStill = nil
        preview = nil
        capture = nil
        alignment = nil
        if let take { storage.delete(take) }
        take = nil
    }

    private static var hostNow: CMTime { CMClockGetTime(CMClockGetHostTimeClock()) }
}

// MARK: - Review and saving

extension GhostRecordingSession {

    private var earlyStopNotice: GhostNotice? {
        switch stopReason {
        case nil, .user, .closed: nil
        case .interrupted: GhostNotice(text: "Recording stopped early because it was interrupted. The part before that is kept.")
        case .cameraFailed: GhostNotice(text: "The camera stopped early. The part before that is kept.")
        case .referencePaused: GhostNotice(text: "The clip paused, so recording stopped. The part before that is kept.")
        case .lowSpace: GhostNotice(text: "Recording stopped because this device is almost full.")
        }
    }

    func update(_ change: (inout GhostSettings) -> Void) {
        guard phase != .exporting else { return }
        var updated = settings
        change(&updated)
        guard updated != settings else { return }
        settings = updated
        // The saved video no longer matches what's on screen.
        if phase == .saved { phase = .review }
        previewPlayer.isMuted = updated.audio == .silent
        if previewStill == nil {
            previewPlayer.currentItem?.videoComposition = preview?.videoComposition(settings: updated)
        } else {
            showStill()
        }
    }

    func save() {
        guard phase == .review, work == nil else { return }
        exportProgress = 0
        phase = .exporting
        previewPlayer.pause()
        work = Task {
            await runSave()
            work = nil
        }
    }

    func cancelSave() {
        guard phase == .exporting else { return }
        work?.cancel()
    }

    private func composite(audio: GhostSettings.Audio) async throws -> GhostComposite {
        guard let capture, let alignment else { throw GhostFailure.exportFailed("The recording is gone.") }
        return try await GhostComposite.build(
            reference: reference.asset,
            quarterTurns: reference.quarterTurns,
            capture: AVURLAsset(url: capture.url),
            alignment: alignment,
            audio: audio
        )
    }

    private func showPreview() async throws {
        let composite = try await composite(audio: .reference)
        preview = composite
        let item = AVPlayerItem(asset: composite.composition)
        item.videoComposition = composite.videoComposition(settings: settings)
        // The iOS 27.0 simulator can't play any video composition, Apple's
        // own compositor included (-12784), though it renders and exports them.
        previewFailure = item.publisher(for: \.status)
            .filter { $0 == .failed }
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.showStill() }
        previewPlayer.replaceCurrentItem(with: item)
        previewPlayer.isMuted = settings.audio == .silent
    }

    /// Renders the middle of the take with the current settings. A newer
    /// call replaces one still rendering, so a dragged slider keeps up.
    private func showStill() {
        guard let preview else { return }
        previewPlayer.pause()
        let generator = AVAssetImageGenerator(asset: preview.composition)
        generator.videoComposition = preview.videoComposition(settings: settings)
        let middle = CMTimeMultiplyByRatio(preview.composition.duration, multiplier: 1, divisor: 2)
        stillTask?.cancel()
        stillTask = Task { [weak self] in
            guard let image = try? await generator.image(at: middle).image, !Task.isCancelled else { return }
            self?.previewStill = UIImage(cgImage: image)
        }
    }

    private func runSave() async {
        let background = UIApplication.shared.beginBackgroundTask(withName: "Ghost export")
        defer { UIApplication.shared.endBackgroundTask(background) }
        guard let take else { return }
        do {
            // Before the slow part: a "no" shouldn't cost an export.
            guard await saver.requestAccess() else { throw GhostFailure.photosDenied }
            guard let alignment, storage.hasRoom(forSeconds: alignment.duration.seconds) else {
                throw GhostFailure.notEnoughSpace
            }
            let composite = try await composite(audio: settings.audio)
            try await GhostExporter.export(composite, settings: settings, to: take.exportURL) { [weak self] in
                self?.exportProgress = $0
            }
            defer { try? FileManager.default.removeItem(at: take.exportURL) }
            try Task.checkCancellation()
            try await saver.save(videoAt: take.exportURL)
            phase = .saved
        } catch {
            phase = .review
            guard !Task.isCancelled else { return }
            notice = GhostNotice(error as? GhostFailure ?? .exportFailed(error.localizedDescription))
        }
    }
}

struct GhostNotice: Identifiable, Equatable {
    let id = UUID()
    let text: String
    var offersSettings = false

    init(text: String) {
        self.text = text
    }

    init(_ failure: GhostFailure) {
        text = failure.localizedDescription
        offersSettings = failure.isFixedInSettings
    }
}
