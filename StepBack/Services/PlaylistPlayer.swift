import AVFoundation
import Foundation

/// Plays a routine through one `AVPlayer`, moving to the next step when a
/// pattern reaches its end.
///
/// Separate from `PracticePlayerViewModel`, which is built around one clip
/// and loops its segments; here the source changes at every step.
@MainActor
final class PlaylistPlayer: ObservableObject {

    @Published private(set) var queue = PlaylistQueue()
    /// Whether the routine is meant to be running. Stays true while the
    /// next video loads, so the button doesn't flicker between steps.
    @Published private(set) var isPlaying = false
    @Published private(set) var isLoading = false

    let player = AVPlayer()

    /// Fired when a stale Photos identifier was healed, with the clip's id
    /// and its fresh identifier, so the owner can save it.
    var onLocalIdentifierRemapped: ((UUID, String) -> Void)?

    private let photosService: PhotosServicing
    private var assets: [UUID: AVURLAsset] = [:]
    private var loadTask: Task<Void, Never>?
    private var preloadTask: Task<Void, Never>?
    /// The step in the player, ready to start or resume.
    private var loadedStep: PlaylistStep?
    private nonisolated(unsafe) var observers: [NSObjectProtocol] = []

    init(photosService: PhotosServicing = PhotosService()) {
        self.photosService = photosService
        observePlayback()
    }

    deinit {
        loadTask?.cancel()
        preloadTask?.cancel()
        for observer in observers {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    // MARK: - Transport

    func togglePlayPause() {
        if isPlaying { pause() } else { play() }
    }

    /// Resumes the current step, or starts the routine from the top.
    func play() {
        guard let current = queue.current else {
            start(queue.selectFirst())
            return
        }
        isPlaying = true
        if loadedStep == current {
            player.playImmediately(atRate: Float(current.speed))
        } else if !isLoading {
            start(current)
        }
    }

    func pause() {
        isPlaying = false
        player.pause()
    }

    func play(_ id: UUID) {
        start(queue.select(id))
    }

    func skipForward() {
        guard let step = queue.skipForward() else { return }
        start(step)
    }

    func skipBackward() {
        guard let step = queue.skipBackward() else { return }
        start(step)
    }

    func cycleRepeatMode() {
        queue.repeatMode = queue.repeatMode.next
        preloadUpcoming()
    }

    /// Takes on an edited routine. Playback carries on undisturbed unless
    /// the step it was on has gone or its pattern has changed.
    func update(steps: [PlaylistStep]) {
        guard steps != queue.steps else { return }
        let previous = queue.current
        queue.replaceSteps(steps)
        guard let previous else { return }
        guard let current = queue.current else {
            finish()
            return
        }
        if current != previous {
            if isPlaying {
                start(current)
            } else {
                // Paused: don't start playing because of an edit, but don't
                // leave the old picture up either.
                unload()
            }
        } else {
            preloadUpcoming()
        }
    }

    /// How far through the current step playback is, 0 to 1.
    var progress: Double {
        guard let loadedStep else { return 0 }
        let elapsed = player.currentTime().seconds - loadedStep.startSeconds
        guard elapsed.isFinite else { return 0 }
        return min(1, max(0, elapsed / (loadedStep.endSeconds - loadedStep.startSeconds)))
    }

    // MARK: - Loading

    /// Loads a step and plays it. Nil means there is nothing left to play.
    private func start(_ step: PlaylistStep?) {
        guard let step else {
            finish()
            return
        }
        isPlaying = true
        if loadedStep == step, player.currentItem?.status == .readyToPlay {
            seekToStart(of: step)
            player.playImmediately(atRate: Float(step.speed))
            return
        }
        unload()
        isLoading = true
        loadTask = Task { [weak self] in
            await self?.load(step)
        }
    }

    private func load(_ step: PlaylistStep) async {
        do {
            let asset = try await asset(for: step)
            let duration = try await asset.load(.duration).seconds
            guard !Task.isCancelled else { return }
            guard step.startSeconds < duration else { throw PlaylistPlayerError.outsideVideo }

            let item = AVPlayerItem(asset: asset)
            item.audioTimePitchAlgorithm = .timeDomain
            // The item reports reaching this time as its end, which is what
            // moves the routine on. More exact than polling the clock.
            item.forwardPlaybackEndTime = CMTime(
                seconds: min(step.endSeconds, duration), preferredTimescale: 600
            )
            player.replaceCurrentItem(with: item)
            loadedStep = step
            isLoading = false
            seekToStart(of: step)
            // Pressing pause while it loaded still counts.
            if isPlaying {
                player.playImmediately(atRate: Float(step.speed))
            }
            preloadUpcoming()
        } catch {
            guard !Task.isCancelled else { return }
            moveOnAfterFailure()
        }
    }

    private func asset(for step: PlaylistStep) async throws -> AVURLAsset {
        if let localFileURL = step.localFileURL {
            return AVURLAsset(url: localFileURL)
        }
        if let cached = assets[step.clipID] { return cached }
        let resolved = try await photosService.resolveAVAsset(
            localIdentifier: step.assetIdentifier,
            cloudIdentifier: step.cloudAssetIdentifier
        )
        assets[step.clipID] = resolved.asset
        if let healed = resolved.remappedLocalIdentifier {
            onLocalIdentifierRemapped?(step.clipID, healed)
        }
        return resolved.asset
    }

    /// Fetches the next step's video while this one plays, so a clip that
    /// has to come from iCloud doesn't stall the routine.
    private func preloadUpcoming() {
        preloadTask?.cancel()
        guard loadedStep != nil, let upcoming = queue.upcoming else { return }
        preloadTask = Task { [weak self] in
            let asset = try? await self?.asset(for: upcoming)
            _ = try? await asset?.load(.duration)
        }
    }

    private func seekToStart(of step: PlaylistStep) {
        player.seek(
            to: CMTime(seconds: step.startSeconds, preferredTimescale: 600),
            toleranceBefore: .zero,
            toleranceAfter: .zero
        )
    }

    private func unload() {
        loadTask?.cancel()
        loadTask = nil
        isLoading = false
        loadedStep = nil
        player.pause()
        player.replaceCurrentItem(with: nil)
    }

    private func finish() {
        unload()
        preloadTask?.cancel()
        isPlaying = false
    }

    private func moveOnAfterFailure() {
        let next = queue.advanceAfterFailure()
        if isPlaying {
            start(next)
        } else {
            unload()
        }
    }

    // MARK: - Player events

    private func observePlayback() {
        observe(.AVPlayerItemDidPlayToEndTime) { player, note in
            guard note.object as? AVPlayerItem === player.player.currentItem else { return }
            player.start(player.queue.advanceAfterFinishing())
        }
        observe(.AVPlayerItemFailedToPlayToEndTime) { player, note in
            guard note.object as? AVPlayerItem === player.player.currentItem else { return }
            player.moveOnAfterFailure()
        }
        // The system stopped us: a phone call, or headphones pulled out.
        observe(AVAudioSession.interruptionNotification) { player, note in
            let type = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            if type == AVAudioSession.InterruptionType.began.rawValue { player.pause() }
        }
        observe(AVAudioSession.routeChangeNotification) { player, note in
            let reason = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
            if reason == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue { player.pause() }
        }
    }

    private func observe(
        _ name: Notification.Name,
        handler: @escaping @MainActor (PlaylistPlayer, Notification) -> Void
    ) {
        observers.append(
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                // queue: .main → safe to assume MainActor.
                MainActor.assumeIsolated {
                    guard let self else { return }
                    handler(self, note)
                }
            }
        )
    }
}

enum PlaylistPlayerError: Error {
    /// The pattern starts after the video ends, as when a replacement file
    /// is shorter than the one it was marked on.
    case outsideVideo
}
