import Charts
import SwiftData
import SwiftUI

// MARK: - After a take

/// The line or two under a results card saying how this take sits against
/// the ones before it.
struct DrillTakeFooter: View {
    let run: ListeningDrillState
    let take: DrillTake?
    let bpm: Double

    var body: some View {
        if run.phase == .finished {
            if let record = take.flatMap(DrillTakeRecord.init) {
                DrillComparisonCard(take: record, bpm: bpm)
            } else if run.wasSkipped {
                Text("You moved around the track during this take, so it isn't in your history.")
                    .font(Theme.Font.caption)
                    .foregroundStyle(Theme.Color.textTertiary)
            }
        }
    }
}

private struct DrillComparisonCard: View {
    let take: DrillTakeRecord
    let bpm: Double
    @Query private var stored: [DrillTake]

    init(take: DrillTakeRecord, bpm: Double) {
        self.take = take
        self.bpm = bpm
        let raw = take.exercise.rawValue
        _stored = Query(filter: #Predicate<DrillTake> { $0.exerciseRaw == raw })
    }

    var body: some View {
        let records = stored.compactMap(DrillTakeRecord.init)
        let lines = DrillProgressText.comparison(for: take, in: records)
        if let change = DrillTolerance.change(after: take, in: records, bpm: bpm) {
            CatchWindowChangeCard(change: change, exercise: take.exercise)
        }
        VStack(alignment: .leading, spacing: 4) {
            Text(lines.title)
                .font(.system(.footnote, design: .rounded, weight: .semibold))
                .foregroundStyle(Theme.Color.textPrimary)
            if let detail = lines.detail {
                Text(detail)
                    .font(Theme.Font.caption)
                    .foregroundStyle(Theme.Color.textSecondary)
            }
            if take.exercise.isMarkedOnTime {
                Text(CatchWindowText.onTimeNote)
                    .font(Theme.Font.caption)
                    .foregroundStyle(Theme.Color.textTertiary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Theme.Color.surface, in: RoundedRectangle(cornerRadius: Theme.Metrics.cornerRadius))
    }
}

private extension ListeningExercise {
    /// Phrase drills show how many 1s were caught on the results card but
    /// track the share that was on time, so the two need telling apart.
    var isMarkedOnTime: Bool {
        self == .phraseCatcher || self == .countItOut
    }
}

// MARK: - Wording

/// What the numbers are allowed to say. Kept apart from the views so tests
/// can hold it to not claiming more than the takes support.
enum DrillProgressText {

    struct Lines: Equatable {
        let title: String
        let detail: String?
    }

    static func comparison(for take: DrillTakeRecord, in records: [DrillTakeRecord]) -> Lines {
        guard let speed = take.speed else {
            return Lines(title: "Saved", detail: "The speed changed during this take, so it isn't compared with others.")
        }
        if take.exercise == .findTheOne {
            return answerTally(for: take, speed: speed, in: records)
        }
        let result = DrillProgress.comparison(for: take, in: records)
        let pace = speedSuffix(speed)
        let onTime = take.exercise.isMarkedOnTime
        let suffix = onTime ? " on time" : ""
        guard let previous = result.previous else {
            let first = "First \(take.exercise.title) take\(pace)"
            return Lines(title: onTime ? "\(first): \(take.percent)% on time" : first, detail: "The next one has this to compare with.")
        }
        guard let range = result.range else {
            let now = onTime ? "\(take.percent)% on time. " : ""
            let last = "\(now)Last take\(pace): \(previous.percent)%\(suffix)"
            return Lines(
                title: previous.averageOffsetMs.map { "\(last), \(offset($0))" } ?? last,
                detail: "After \(DrillProgress.window) earlier takes you'll see your usual range."
            )
        }
        let span = range.lowerBound == range.upperBound
            ? "\(range.lowerBound)%"
            : "\(range.lowerBound)–\(range.upperBound)%"
        let scope = "your last \(DrillProgress.window) takes\(pace)"
        let title = switch result.standing {
        case .above: "Higher than \(scope) (\(span))"
        case .below: "Lower than \(scope) (\(span))"
        case .within, .tooFew: "In the range of \(scope) (\(span))"
        }
        return Lines(
            title: onTime ? "\(take.percent)% on time. \(title)" : title,
            detail: biasLine(now: take.averageOffsetMs, usual: result.usualBiasMs)
        )
    }

    static func trend(_ trend: DrillTrend, exercise: ListeningExercise) -> String {
        let size = DrillProgress.window(for: exercise)
        let unit = exercise.isContinuous ? "takes" : "answers"
        switch trend {
        case let .notEnough(have, need):
            return "\(have) of the \(need) \(unit) needed to show a trend."
        case let .noClearChange(from, to):
            return "No clear change: \(to)% over the last \(size) \(unit), \(from)% over the \(size) before."
        case let .improving(from, to):
            return "Improving: \(to)% over the last \(size) \(unit), up from \(from)% over the \(size) before."
        case let .slipping(from, to):
            return "Slipping: \(to)% over the last \(size) \(unit), down from \(from)% over the \(size) before."
        }
    }

    /// "32ms late", "8ms early", or "0ms".
    static func offset(_ milliseconds: Double) -> String {
        let rounded = Int(milliseconds.rounded())
        guard rounded != 0 else { return "0ms" }
        return "\(abs(rounded))ms \(rounded < 0 ? "early" : "late")"
    }

    private static func biasLine(now: Double?, usual: Double?) -> String? {
        guard let now, let usual else { return nil }
        return "On average \(offset(now)) this time; \(offset(usual)) across those \(DrillProgress.window)."
    }

    private static func answerTally(
        for take: DrillTakeRecord,
        speed: Double,
        in records: [DrillTakeRecord]
    ) -> Lines {
        let earlier = DrillProgress.takes(of: take.exercise, speed: speed, in: records)
            .filter { $0.id != take.id && $0.date <= take.date }
        guard !earlier.isEmpty else {
            return Lines(title: "First answer\(speedSuffix(speed))", detail: guessing)
        }
        let recent = (earlier + [take]).suffix(DrillProgress.answerWindow)
        let found = recent.filter { $0.answer?.landedOnOne == true }.count
        return Lines(
            title: "Found the one in \(found) of your last \(recent.count)\(speedSuffix(speed))",
            detail: guessing
        )
    }

    static let guessing = "Pure guessing gets about 1 in 4."

    private static func speedSuffix(_ speed: Double) -> String {
        SpeedFormatter.equals(speed, 1) ? "" : " at \(SpeedFormatter.pill(speed))"
    }
}

// MARK: - History screen

/// Progress per drill: where the recent takes average out, whether that has
/// moved, and the takes themselves.
struct DrillHistoryView: View {
    @Query(sort: \DrillTake.date, order: .reverse) private var stored: [DrillTake]
    @State private var pickedExercise: ListeningExercise?
    @State private var pickedSpeed: Double?

    private static let recentLimit = 30

    var body: some View {
        let records = stored.compactMap(DrillTakeRecord.init)
        let exercise = pickedExercise ?? records.first?.exercise ?? .tapTheBeat
        let speeds = DrillProgress.speeds(of: exercise, in: records)
        let speed = pickedSpeed ?? speeds.first
        let takes = DrillProgress.takes(of: exercise, speed: speed, in: records)
        let recent = records.filter { $0.exercise == exercise }.prefix(Self.recentLimit)

        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                ExercisePicker(selected: exercise) { picked in
                    pickedExercise = picked
                    pickedSpeed = nil
                }
                HStack {
                    Text(exercise.title)
                        .font(Theme.Font.title)
                        .foregroundStyle(Theme.Color.textPrimary)
                    Spacer()
                    if speeds.count > 1, let speed {
                        speedMenu(speeds: speeds, selected: speed)
                    }
                }
                if recent.isEmpty {
                    Text("No takes yet. Open a track, turn on Drills, and finish a \(exercise.title) take.")
                        .font(Theme.Font.caption)
                        .foregroundStyle(Theme.Color.textSecondary)
                } else {
                    if let summary = DrillProgress.summary(of: takes) {
                        DrillSummaryCard(exercise: exercise, takes: takes, summary: summary)
                    }
                    Text("Recent takes")
                        .font(Theme.Font.bodyEmphasized)
                        .foregroundStyle(Theme.Color.textPrimary)
                    LazyVStack(spacing: 8) {
                        ForEach(recent) { DrillTakeRow(take: $0) }
                    }
                }
            }
            .padding(16)
        }
        .background(Theme.Color.background.ignoresSafeArea())
        .navigationTitle("Progress")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Theme.Color.background, for: .navigationBar)
        .toolbarColorScheme(.dark, for: .navigationBar)
    }

    private func speedMenu(speeds: [Double], selected: Double) -> some View {
        Menu {
            ForEach(speeds, id: \.self) { speed in
                Button(SpeedFormatter.pill(speed)) { pickedSpeed = speed }
            }
        } label: {
            Label("At \(SpeedFormatter.pill(selected))", systemImage: "chevron.up.chevron.down")
                .font(.system(.footnote, design: .rounded, weight: .semibold))
                .foregroundStyle(Theme.Color.textPrimary)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(Theme.Color.surfaceElevated, in: Capsule())
        }
    }
}

// MARK: - Summary

private struct DrillSummaryCard: View {
    let exercise: ListeningExercise
    let takes: [DrillTakeRecord]
    let summary: DrillSummary

    /// Enough to see a direction without squeezing the points together.
    private static let chartLimit = 30

    private var charted: [(number: Int, take: DrillTakeRecord)] {
        let shown = takes.suffix(Self.chartLimit)
        let first = takes.count - shown.count + 1
        return shown.enumerated().map { (first + $0.offset, $0.element) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("\(summary.averagePercent)%")
                        .font(.system(size: 44, weight: .black, design: .rounded))
                        .foregroundStyle(Theme.Color.accent)
                    Text(headlineLabel)
                        .font(Theme.Font.caption)
                        .foregroundStyle(Theme.Color.textSecondary)
                }
                if let bias = summary.biasMs {
                    Text(timingLine(bias: bias))
                        .font(Theme.Font.caption)
                        .foregroundStyle(Theme.Color.textSecondary)
                }
                Text(DrillProgressText.trend(DrillProgress.trend(of: takes), exercise: exercise))
                    .font(Theme.Font.caption)
                    .foregroundStyle(Theme.Color.textSecondary)
                if exercise.isMarkedOnTime {
                    Text(CatchWindowText.onTimeNote)
                        .font(Theme.Font.caption)
                        .foregroundStyle(Theme.Color.textTertiary)
                }
                if exercise == .findTheOne {
                    Text(DrillProgressText.guessing)
                        .font(Theme.Font.caption)
                        .foregroundStyle(Theme.Color.textTertiary)
                }
            }
            if exercise == .findTheOne {
                AnswerStrip(answers: charted.map { $0.take })
            } else if takes.count > 1 {
                percentChart
                if exercise == .tapTheBeat {
                    biasChart
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Theme.Color.surface, in: RoundedRectangle(cornerRadius: Theme.Metrics.cornerRadius))
    }

    private var headlineLabel: String {
        let what = switch exercise {
        case .tapTheBeat: "on the beat"
        case .findTheOne: "found the one"
        case .phraseCatcher, .countItOut: "on time"
        }
        let unit = exercise.isContinuous ? "take" : "answer"
        return summary.count == 1 ? "\(what), 1 \(unit)" : "\(what), last \(summary.count) \(unit)s"
    }

    private func timingLine(bias: Double) -> String {
        guard let spread = summary.spreadMs else { return timingSummary(bias) }
        return "\(timingSummary(bias)) Taps that counted typically vary by ±\(Int(spread.rounded()))ms."
    }

    private var percentChart: some View {
        VStack(alignment: .leading, spacing: 6) {
            chartTitle(exercise == .tapTheBeat ? "On the beat, by take" : "On time, by take")
            Chart(charted, id: \.take.id) { point in
                LineMark(x: .value("Take", point.number), y: .value("Percent", point.take.percent))
                    .lineStyle(StrokeStyle(lineWidth: 2))
                PointMark(x: .value("Take", point.number), y: .value("Percent", point.take.percent))
                    .symbolSize(50)
            }
            .foregroundStyle(Theme.Color.accent)
            .chartYScale(domain: 0...100)
            .chartYAxis {
                AxisMarks(values: [0, 50, 100]) { value in
                    AxisGridLine().foregroundStyle(Theme.Color.divider)
                    AxisValueLabel { Text("\(value.as(Int.self) ?? 0)%") }
                        .foregroundStyle(Theme.Color.textTertiary)
                }
            }
            .modifier(TakeAxis(range: takeRange))
            .frame(height: 140)
        }
    }

    private var biasChart: some View {
        // Always symmetric, so the zero line sits mid-chart and early and
        // late are read by side rather than by checking the axis.
        let largest = charted.compactMap { $0.take.averageOffsetMs }.map(abs).max() ?? 0
        let limit = max(50, (largest / 50).rounded(.up) * 50)
        return VStack(alignment: .leading, spacing: 6) {
            chartTitle("Early or late, by take")
            Chart {
                RuleMark(y: .value("On the beat", 0))
                    .lineStyle(StrokeStyle(lineWidth: 1))
                    .foregroundStyle(Theme.Color.textTertiary)
                ForEach(charted, id: \.take.id) { point in
                    if let average = point.take.averageOffsetMs {
                        PointMark(x: .value("Take", point.number), y: .value("Offset", average))
                            .symbolSize(50)
                            .foregroundStyle(Theme.Color.speedCyan)
                    }
                }
            }
            .chartYScale(domain: -limit...limit)
            .chartYAxis {
                AxisMarks(values: [-limit, 0, limit]) { value in
                    AxisGridLine().foregroundStyle(Theme.Color.divider)
                    AxisValueLabel { Text(DrillProgressText.offset(value.as(Double.self) ?? 0)) }
                        .foregroundStyle(Theme.Color.textTertiary)
                }
            }
            .modifier(TakeAxis(range: takeRange))
            .frame(height: 110)
        }
    }

    private var takeRange: ClosedRange<Int> {
        (charted.first?.number ?? 1)...(charted.last?.number ?? 1)
    }

    private func chartTitle(_ text: String) -> some View {
        Text(text)
            .font(.system(.caption, design: .rounded, weight: .semibold))
            .foregroundStyle(Theme.Color.textPrimary)
    }
}

/// Takes in order rather than by date: several usually land within a few
/// minutes, which a time axis would stack on one spot.
private struct TakeAxis: ViewModifier {
    let range: ClosedRange<Int>

    func body(content: Content) -> some View {
        content
            .chartXScale(domain: range, range: .plotDimension(padding: 8))
            .chartXAxis {
                AxisMarks(values: [range.lowerBound, range.upperBound]) { value in
                    AxisValueLabel(anchor: value.index == 0 ? .topLeading : .topTrailing) {
                        Text("Take \(value.as(Int.self) ?? 0)")
                    }
                    .foregroundStyle(Theme.Color.textTertiary)
                }
            }
    }
}

/// Find the One as what it is — a run of right and wrong answers — rather
/// than a line swinging between 0 and 100%.
private struct AnswerStrip: View {
    let answers: [DrillTakeRecord]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Answers, oldest first")
                .font(.system(.caption, design: .rounded, weight: .semibold))
                .foregroundStyle(Theme.Color.textPrimary)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 22), spacing: 6)], alignment: .leading, spacing: 6) {
                ForEach(answers) { take in
                    let found = take.answer?.landedOnOne == true
                    Image(systemName: found ? "checkmark.circle.fill" : "xmark.circle")
                        .foregroundStyle(found ? Theme.Color.speedGreen : DrillPalette.error)
                        .accessibilityLabel(found ? "Found the one" : "Missed the one")
                }
            }
        }
    }
}

// MARK: - Row

private struct DrillTakeRow: View {
    let take: DrillTakeRecord

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(take.clipTitle.isEmpty ? "Untitled clip" : take.clipTitle)
                    .font(Theme.Font.bodyEmphasized)
                    .foregroundStyle(Theme.Color.textPrimary)
                    .lineLimit(1)
                Text(context)
                    .font(Theme.Font.caption)
                    .foregroundStyle(Theme.Color.textTertiary)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 4) {
                Text(result)
                    .font(.system(.body, design: .rounded, weight: .bold))
                    .foregroundStyle(Theme.Color.textPrimary)
                if let timing = (take.answer?.offsetMs ?? take.averageOffsetMs) {
                    Text(DrillProgressText.offset(timing))
                        .font(Theme.Font.caption)
                        .foregroundStyle(Theme.Color.textSecondary)
                }
            }
        }
        .padding(12)
        .background(Theme.Color.surface, in: RoundedRectangle(cornerRadius: Theme.Metrics.cornerRadius))
        .accessibilityElement(children: .combine)
    }

    private var context: String {
        let when = "\(LibraryFormatter.shortDate(take.date)), \(take.date.formatted(date: .omitted, time: .shortened))"
        return "\(when) · \(take.speed.map(SpeedFormatter.pill) ?? "mixed speeds")"
    }

    private var result: String {
        guard take.exercise == .findTheOne else { return "\(take.percent)%" }
        guard let count = take.answer?.measurePosition else { return "Not the one" }
        return count == 1 ? "Found it" : "Count \(count)"
    }
}
