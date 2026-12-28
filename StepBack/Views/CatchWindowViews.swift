import SwiftData
import SwiftUI

/// What the app says about the catch window. Apart from the views so tests
/// can check it.
enum CatchWindowText {

    static func current(seconds: Double, exercise: ListeningExercise) -> String {
        let target = exercise.gradesEveryBeat ? "a beat" : "the 1"
        return "Taps count within \(milliseconds(seconds))ms of \(target)."
    }

    static func title(_ change: DrillTolerance.Change) -> String {
        let to = milliseconds(change.to)
        let from = milliseconds(change.from)
        return change.isTighter
            ? "Next take is a little stricter: within \(to)ms, was \(from)ms"
            : "Next take is more forgiving: within \(to)ms, was \(from)ms"
    }

    static func reason(_ change: DrillTolerance.Change, exercise: ListeningExercise) -> String {
        let measure = "Your progress is always measured the same way."
        guard change.isTighter else {
            return "The last few takes were hard to catch, so you get more room. \(measure)"
        }
        let target = exercise.gradesEveryBeat ? "beats" : "1s"
        return "You've been catching most of the \(target), and close. \(measure)"
    }

    static let onTimeNote = "On time means within \(Int(StepRating.goodLimitMs))ms of the 1. "
        + "That never changes, even when the drill gets stricter."

    static func milliseconds(_ seconds: Double) -> Int {
        Int((seconds * 1_000).rounded())
    }
}

/// How close the next take asks for, shown before it starts.
struct CatchWindowNote: View {
    let exercise: ListeningExercise
    let speed: Double
    let bpm: Double
    let beatPulseOn: Bool
    @Query private var stored: [DrillTake]

    init(exercise: ListeningExercise, speed: Double, bpm: Double, beatPulseOn: Bool) {
        self.exercise = exercise
        self.speed = speed
        self.bpm = bpm
        self.beatPulseOn = beatPulseOn
        let raw = exercise.rawValue
        _stored = Query(filter: #Predicate<DrillTake> { $0.exerciseRaw == raw })
    }

    var body: some View {
        Text(lines.joined(separator: " "))
            .font(Theme.Font.caption)
            .foregroundStyle(Theme.Color.textTertiary)
    }

    private var lines: [String] {
        var lines: [String] = []
        if exercise.isContinuous, bpm > 0 {
            let level = DrillTolerance.level(
                for: exercise,
                speed: speed,
                in: stored.compactMap(DrillTakeRecord.init)
            )
            lines.append(CatchWindowText.current(
                seconds: DrillTolerance.seconds(atLevel: level, bpm: bpm),
                exercise: exercise
            ))
        }
        if beatPulseOn {
            lines.append(exercise.isContinuous
                ? "The beat pulse plays you in, then stops when scoring starts."
                : "The beat pulse is off during this drill.")
        }
        return lines
    }
}

/// Says that the window moved, and why, right after the take that moved it.
struct CatchWindowChangeCard: View {
    let change: DrillTolerance.Change
    let exercise: ListeningExercise

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: change.isTighter
                ? "arrow.right.and.line.vertical.and.arrow.left"
                : "arrow.left.and.line.vertical.and.arrow.right")
                .foregroundStyle(Theme.Color.accent)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(CatchWindowText.title(change))
                    .font(.system(.footnote, design: .rounded, weight: .semibold))
                    .foregroundStyle(Theme.Color.textPrimary)
                Text(CatchWindowText.reason(change, exercise: exercise))
                    .font(Theme.Font.caption)
                    .foregroundStyle(Theme.Color.textSecondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Theme.Color.surface, in: RoundedRectangle(cornerRadius: Theme.Metrics.cornerRadius))
        .accessibilityElement(children: .combine)
    }
}

extension ModelContext {
    /// The catch window for a take about to start, from the saved takes.
    func catchWindow(for exercise: ListeningExercise, speed: Double, bpm: Double) -> Double {
        let raw = exercise.rawValue
        let takes = try? fetch(FetchDescriptor<DrillTake>(predicate: #Predicate { $0.exerciseRaw == raw }))
        let level = DrillTolerance.level(
            for: exercise,
            speed: speed,
            in: (takes ?? []).compactMap(DrillTakeRecord.init)
        )
        return DrillTolerance.seconds(atLevel: level, bpm: bpm)
    }
}
