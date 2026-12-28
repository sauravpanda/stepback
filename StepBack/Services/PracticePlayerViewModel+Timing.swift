import AVFoundation
import Foundation

extension PracticePlayerViewModel {

    /// Transport position read straight from the player, for grading taps.
    ///
    /// `currentTime` is only refreshed by the 0.1s periodic observer, which
    /// is the right cadence for driving UI but leaves it up to 100ms stale
    /// — far too coarse to score against, when `StepRating` calls anything
    /// under 50ms "perfect". Falls back to the published value when the
    /// player reports a non-finite time (nothing loaded yet).
    var precisePlaybackTime: Double {
        let seconds = player.currentTime().seconds
        guard seconds.isFinite else { return currentTime }
        return max(0, min(seconds, duration))
    }
}
