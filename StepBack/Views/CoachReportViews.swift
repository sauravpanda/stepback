import SwiftUI

struct CoachSection: View {
    let title: String
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(.subheadline, design: .rounded, weight: .bold))
                .foregroundStyle(Theme.Color.textPrimary)
            Text(text)
                .font(.subheadline)
                .foregroundStyle(Theme.Color.textSecondary)
        }
    }
}

/// The measured side of a report, under the coach's prose: movement
/// quality, which habits came up most, and the patterns danced.
struct CoachAnalysis: View {
    let report: CoachReport

    var body: some View {
        if let movement = report.movement {
            let facts = [
                movement.count1.map { "Count 1: \($0)" },
                movement.rhythm.map { "Triples: \($0)" },
                movement.body
            ].compactMap { $0 }
            if !facts.isEmpty {
                CoachSection(title: "Movement", text: facts.joined(separator: "\n"))
            }
        }
        if let stats = report.stats {
            if !stats.habits.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    CoachSection(title: "What came up most", text: "Notes that touch each area")
                    ForEach(stats.habits, id: \.label) { habit in
                        habitBar(habit, most: stats.habits.map(\.count).max() ?? 1)
                    }
                }
            }
            CoachSection(
                title: "Time standing still",
                text: String(
                    format: "%.1f s stalled, %.1f s before the first step", stats.stallSeconds, stats.openingSeconds
                )
            )
        }
        if let patterns = report.patterns, !patterns.isEmpty {
            CoachSection(title: "Patterns danced", text: patterns.joined(separator: ", "))
        }
    }

    private func habitBar(_ habit: CoachStats.Habit, most: Int) -> some View {
        HStack(spacing: 8) {
            Text(habit.label)
                .font(Theme.Font.caption)
                .foregroundStyle(Theme.Color.textSecondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            Capsule()
                .fill(Theme.Color.speedOrange)
                .frame(width: 90 * CGFloat(habit.count) / CGFloat(max(1, most)), height: 6)
                .frame(width: 90, alignment: .leading)
            Text("\(habit.count)")
                .font(Theme.Font.timestamp)
                .foregroundStyle(Theme.Color.textPrimary)
                .frame(width: 24, alignment: .trailing)
        }
        .accessibilityElement(children: .combine)
    }
}

struct CoachMomentRow: View {
    let moment: CoachMoment
    let isActive: Bool
    let onPlay: () -> Void
    /// Freezes the video on one of the coach's frames.
    let onStep: (Double) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            summary
            if isActive, let steps = moment.steps, !steps.isEmpty {
                DisclosureGroup("Frame by frame (\(steps.count))") {
                    ForEach(Array(steps.enumerated()), id: \.offset) { _, step in
                        stepRow(step)
                    }
                }
                .font(.system(.footnote, design: .rounded, weight: .semibold))
                .tint(Theme.Color.accent)
            }
        }
        .padding(12)
        .background(Theme.Color.surfaceElevated, in: RoundedRectangle(cornerRadius: 12))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(isActive ? Theme.Color.accent : .clear, lineWidth: 1.5)
        )
    }

    private func stepRow(_ step: CoachMoment.Step) -> some View {
        Button { onStep(step.time) } label: {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(SpeedFormatter.timestamp(step.time))
                        .font(Theme.Font.timestamp)
                        .foregroundStyle(Theme.Color.accent)
                    if let count = step.count, count != "?" {
                        Text("Count \(count)")
                            .font(Theme.Font.caption)
                            .foregroundStyle(Theme.Color.textTertiary)
                    }
                }
                .frame(width: 72, alignment: .leading)
                Text(step.text)
                    .font(.footnote)
                    .foregroundStyle(Theme.Color.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .multilineTextAlignment(.leading)
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var summary: some View {
        Button(action: onPlay) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: moment.kind.systemImage)
                        .foregroundStyle(moment.kind.tint)
                        .accessibilityLabel(moment.kind.label)
                    Text(timeLabel)
                        .font(Theme.Font.timestamp)
                        .foregroundStyle(Theme.Color.textPrimary)
                    if moment.closeLook {
                        Text("Close look")
                            .foregroundStyle(Theme.Color.textTertiary)
                    }
                    if let counts = moment.counts {
                        Text(counts)
                            .foregroundStyle(Theme.Color.textTertiary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: isActive ? "repeat" : "play.fill")
                        .foregroundStyle(Theme.Color.accent)
                }
                .font(.system(.caption, design: .rounded, weight: .semibold))
                Text(moment.text)
                    .font(.subheadline)
                    .foregroundStyle(isActive ? Theme.Color.textPrimary : Theme.Color.textSecondary)
                    .lineLimit(isActive ? nil : 2)
                if isActive, let fix = moment.fix {
                    Text("Drill: \(fix)")
                        .font(.subheadline)
                        .foregroundStyle(Theme.Color.speedGreen)
                }
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var timeLabel: String {
        let start = LibraryFormatter.position(moment.start)
        guard let end = moment.end.map(LibraryFormatter.position), end != start else { return start }
        return "\(start)–\(end)"
    }
}
