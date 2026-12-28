import AVFoundation

/// Plays the reference clip during a take and reports where it is on the
/// host clock. Behind a protocol so session tests don't need real playback.
@MainActor
protocol GhostReferencePlaying: AnyObject {
    var player: AVPlayer { get }
    var isPlaying: Bool { get }
    var hasReachedEnd: Bool { get }
    /// Nil until playback is actually running.
    var anchor: GhostReferenceAnchor? { get }

    /// Parks the clip on the first frame of `range`, buffered and ready.
    func prepare(range: CMTimeRange) async throws
    func start(atHostTime hostTime: CMTime)
    func stop()
}

@MainActor
final class GhostReferencePlayer: GhostReferencePlaying {

    let player: AVPlayer
    private let item: AVPlayerItem
    private var range = CMTimeRange.zero

    init(asset: AVAsset) {
        item = AVPlayerItem(asset: asset)
        player = AVPlayer(playerItem: item)
        // Needed for a start at an exact host time.
        player.automaticallyWaitsToMinimizeStalling = false
        player.allowsExternalPlayback = false
    }

    var isPlaying: Bool { player.rate != 0 }

    var hasReachedEnd: Bool {
        player.currentTime() >= range.end - CMTime(value: 1, timescale: 20)
    }

    /// Read from the item's own timebase, so it reflects when playback
    /// really started rather than when it was asked to.
    var anchor: GhostReferenceAnchor? {
        guard let timebase = item.timebase, CMTimebaseGetRate(timebase) == 1 else { return nil }
        let host = CMClockGetTime(CMClockGetHostTimeClock())
        let time = CMSyncConvertTime(host, from: CMClockGetHostTimeClock(), to: timebase)
        guard time.isNumeric, time >= range.start else { return nil }
        return GhostReferenceAnchor(item: time, host: host)
    }

    func prepare(range: CMTimeRange) async throws {
        self.range = range
        player.pause()
        // Up to 10 s: seeking or prerolling an unready item throws an
        // Objective-C exception.
        for _ in 0..<200 where item.status == .unknown {
            try await Task.sleep(for: .milliseconds(50))
        }
        guard item.status == .readyToPlay else { throw GhostFailure.referenceUnplayable }
        item.forwardPlaybackEndTime = range.end
        await player.seek(to: range.start, toleranceBefore: .zero, toleranceAfter: .zero)
        guard player.rate == 0, item.status == .readyToPlay else { return }
        _ = await player.preroll(atRate: 1)
    }

    func start(atHostTime hostTime: CMTime) {
        player.setRate(1, time: range.start, atHostTime: hostTime)
    }

    func stop() {
        player.pause()
    }
}
