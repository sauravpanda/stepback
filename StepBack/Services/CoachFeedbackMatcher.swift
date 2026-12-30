import Foundation

/// Pairs a clip with the coach's report on the same video.
///
/// Recording time is the key: it survives renames, AirDrop and Photos. The
/// duration only confirms it. It can't stand alone, because competition
/// songs are cut to similar lengths and unrelated clips regularly agree to
/// within a few milliseconds.
enum CoachFeedbackMatcher {

    static let recordingTolerance: Double = 2
    static let durationTolerance: Double = 1

    /// How a clip's playback timeline relates to the video it came from.
    enum Timeline: Equatable {
        case original
        case trimmed(start: Double, end: Double)
        /// Trimmed before trims recorded their source range, so the coach's
        /// timestamps can't be placed on it.
        case unknown
    }

    /// - Parameter duration: The full video's length, or nil when only a
    ///   trimmed length is known and so can't be compared.
    static func report(
        recordedAt: Date,
        duration: Double?,
        in reports: [CoachReport]
    ) -> CoachReport? {
        let recorded = recordedAt.timeIntervalSince1970
        return reports
            .compactMap { report -> (report: CoachReport, gap: Double)? in
                if let duration, abs(duration - report.duration) > durationTolerance { return nil }
                guard let gap = report.recordedAt.map({ abs($0 - recorded) }).min(),
                      gap <= recordingTolerance else { return nil }
                return (report, gap)
            }
            .min { $0.gap < $1.gap }?
            .report
    }

    /// Moves moments onto a trimmed clip's timeline, dropping the ones that
    /// were cut away.
    static func moments(of report: CoachReport, on timeline: Timeline) -> [CoachMoment] {
        switch timeline {
        case .original:
            return report.moments
        case .unknown:
            return []
        case .trimmed(let trimStart, let trimEnd):
            return report.moments.compactMap { moment in
                var shifted = moment
                if let end = moment.end {
                    guard let range = TrimAnnotationShifter.shiftRange(
                        start: moment.start, end: end, trimStart: trimStart, trimEnd: trimEnd
                    ) else { return nil }
                    shifted.start = range.start
                    shifted.end = range.end
                } else {
                    guard let point = TrimAnnotationShifter.shiftPoint(
                        moment.start, trimStart: trimStart, trimEnd: trimEnd
                    ) else { return nil }
                    shifted.start = point
                }
                shifted.steps = moment.steps?.compactMap { step in
                    guard let time = shift([step.time], onto: timeline).first else { return nil }
                    var moved = step
                    moved.time = time
                    return moved
                }
                return shifted
            }
        }
    }

    /// Moves a theme's example times the same way.
    static func shift(_ times: [Double], onto timeline: Timeline) -> [Double] {
        switch timeline {
        case .original: times
        case .unknown: []
        case .trimmed(let start, let end):
            TrimAnnotationShifter.shiftBeatTimes(times, trimStart: start, trimEnd: end)
        }
    }
}

extension DanceClip {
    var coachTimeline: CoachFeedbackMatcher.Timeline {
        guard let trimmedFileName else { return .original }
        guard let bounds = TrimStorage.bounds(fromName: trimmedFileName) else { return .unknown }
        return .trimmed(start: bounds.start, end: bounds.end)
    }
}
