import Foundation
import SwiftData

/// One finished Listen drill, kept so progress can be shown over time.
///
/// Holds the clip's id and title as plain values rather than a
/// relationship: the history has to outlive the clip, and CloudKit would
/// demand an inverse on `DanceClip` for the sake of a link nothing follows.
///
/// Find the One is a single answer, not a scored run, so it fills only the
/// `answer…` columns and leaves the counts at zero.
@Model
final class DrillTake {
    var id: UUID = UUID()
    var date: Date = Date()
    /// `ListeningExercise.rawValue`.
    var exerciseRaw: String = ""

    var clipID: UUID?
    /// The title as it was when the take finished.
    var clipTitle: String = ""

    /// Nil when the speed changed partway through the take.
    var playbackSpeed: Double?

    // Scored drills.
    var hits: Int = 0
    var misses: Int = 0
    var falsePositives: Int = 0
    var perfectHits: Int = 0
    var goodHits: Int = 0
    /// Mean signed offset of the hits. Negative = early.
    var averageOffsetMs: Double?
    /// Standard deviation of the hits' offsets around that mean.
    var offsetSpreadMs: Double?

    // Find the One.
    /// The count landed on; 1 is the right answer.
    var answerCount: Int?
    /// Signed offset to the nearest beat, which need not be a 1.
    var answerOffsetMs: Double?

    init(date: Date = Date(), exercise: ListeningExercise, clipTitle: String) {
        self.date = date
        self.exerciseRaw = exercise.rawValue
        self.clipTitle = clipTitle
    }

    /// The history row for a run, or nil when there is nothing fair to
    /// keep: the take never finished, had no taps, or was skipped around in.
    convenience init?(
        finished run: ListeningDrillState,
        exercise: ListeningExercise,
        clip: DanceClip,
        date: Date = Date()
    ) {
        guard run.phase == .finished, !run.wasSkipped else { return nil }
        guard run.oneShot != nil || !run.taps.isEmpty else { return nil }

        self.init(date: date, exercise: exercise, clipTitle: clip.title)
        clipID = clip.id
        playbackSpeed = run.takeSpeed
        if let answer = run.oneShot {
            answerCount = answer.measurePosition
            answerOffsetMs = answer.offsetMs
        } else if let score = run.score {
            let buckets = score.timingBuckets
            hits = score.hits
            misses = score.misses
            falsePositives = score.falsePositives
            perfectHits = buckets.perfect
            goodHits = buckets.good
            averageOffsetMs = score.averageOffsetMs
            offsetSpreadMs = score.offsetSpreadMs
        }
    }
}
