import Foundation

// MARK: - Shared scoring

extension PhraseScore {

    /// The hits sorted into Practice's step-timing buckets.
    var timingBuckets: BucketCounts {
        StepTimingStats.bucketCounts(offsetsMs.map { StepTap(time: 0, offsetMs: $0) })
    }

    /// Perfect and good hits over every beat that was there to catch — the
    /// Tap the Beat headline.
    var onBeatFraction: Double {
        let buckets = timingBuckets
        return Self.onBeatFraction(cleanHits: buckets.perfect + buckets.good, hits: hits, misses: misses)
    }

    static func onBeatFraction(cleanHits: Int, hits: Int, misses: Int) -> Double {
        let beats = hits + misses
        guard beats > 0 else { return 0 }
        return Double(cleanHits) / Double(beats)
    }

    /// Standard deviation of the hits' offsets: how much the timing
    /// wandered, whatever the bias. Nil below two hits.
    var offsetSpreadMs: Double? {
        guard offsetsMs.count > 1, let mean = averageOffsetMs else { return nil }
        let squares = offsetsMs.reduce(0) { $0 + ($1 - mean) * ($1 - mean) }
        return (squares / Double(offsetsMs.count)).squareRoot()
    }
}

// MARK: - One take, as a value

/// A `DrillTake` read out of the store, so everything below works on plain
/// values.
struct DrillTakeRecord: Equatable, Identifiable {
    var id = UUID()
    var date: Date
    var exercise: ListeningExercise
    var clipTitle = ""
    var speed: Double? = 1
    var hits = 0
    var misses = 0
    var falsePositives = 0
    var cleanHits = 0
    var averageOffsetMs: Double?
    var offsetSpreadMs: Double?
    var answer: FindTheOneResult?

    /// The figure progress is judged by, 0...1. For Find the One it is
    /// simply 1 or 0: found it, or didn't.
    ///
    /// It mustn't depend on the catch window, which tightens as the user
    /// improves (`DrillTolerance`) and would make better takes score lower.
    /// So the phrase drills are re-marked at one fixed standard, a "good"
    /// tap: every tap and every target is counted in the stored totals
    /// whatever the window was, and so are the good taps, because the
    /// window is never narrower than that.
    var headline: Double {
        switch exercise {
        case .tapTheBeat:
            PhraseScore.onBeatFraction(cleanHits: cleanHits, hits: hits, misses: misses)
        case .phraseCatcher, .countItOut:
            PhraseScore(
                hits: cleanHits,
                misses: hits + misses - cleanHits,
                falsePositives: hits + falsePositives - cleanHits
            ).accuracy
        case .findTheOne:
            answer?.landedOnOne == true ? 1 : 0
        }
    }

    /// How the take went by the window it was played with. Says whether
    /// that window suits the user; never use it to compare takes.
    var caughtFraction: Double {
        PhraseScore(hits: hits, misses: misses, falsePositives: falsePositives).accuracy
    }

    /// Rounded the way the screen shows it, so a comparison can never
    /// disagree with the two numbers in it.
    var percent: Int { DrillProgress.percent(headline) }
}

extension DrillTakeRecord {
    /// Nil for an exercise this version of the app doesn't know.
    init?(_ take: DrillTake) {
        guard let exercise = ListeningExercise(rawValue: take.exerciseRaw) else { return nil }
        self.init(
            id: take.id,
            date: take.date,
            exercise: exercise,
            clipTitle: take.clipTitle,
            speed: take.playbackSpeed,
            hits: take.hits,
            misses: take.misses,
            falsePositives: take.falsePositives,
            cleanHits: take.perfectHits + take.goodHits,
            averageOffsetMs: take.averageOffsetMs,
            offsetSpreadMs: take.offsetSpreadMs,
            answer: take.answerOffsetMs.map {
                FindTheOneResult(offsetMs: $0, measurePosition: take.answerCount)
            }
        )
    }
}

// MARK: - Progress

/// How one take sits against the ones before it. Says where it landed, not
/// that anything improved: one take can't show that.
struct DrillComparison: Equatable {
    enum Standing: Equatable {
        case tooFew
        case above
        case within
        case below
    }

    let standing: Standing
    /// Comparable takes before this one, whether or not they fit the window.
    let earlierCount: Int
    let previous: DrillTakeRecord?
    /// Lowest and highest percent across the window.
    let range: ClosedRange<Int>?
    /// Average signed offset across the window.
    let usualBiasMs: Double?
}

enum DrillTrend: Equatable {
    case notEnough(have: Int, need: Int)
    /// The two blocks differ by less than their own scatter explains.
    case noClearChange(from: Int, to: Int)
    case improving(from: Int, to: Int)
    case slipping(from: Int, to: Int)
}

struct DrillSummary: Equatable {
    /// How many takes the averages cover.
    let count: Int
    let averagePercent: Int
    let biasMs: Double?
    let spreadMs: Double?
}

/// Aggregation over drill history.
///
/// Takes are only ever compared at the same exercise *and* speed. Offsets
/// are measured in the track's own time, so 100ms of slop at half speed
/// scores as 50ms: slowing down would otherwise look like getting better.
enum DrillProgress {

    /// Takes behind an average or a "usual" range.
    static let window = 5
    /// Find the One is right or wrong, so it takes more answers to say
    /// anything.
    static let answerWindow = 10
    /// How far apart two blocks must be, in standard errors, to call it a
    /// change. About 95% confidence for blocks of five.
    private static let requiredErrors = 2.3
    /// Differences under five points are never news.
    private static let minimumChange = 0.05

    static func percent(_ fraction: Double) -> Int {
        Int((fraction * 100).rounded())
    }

    static func window(for exercise: ListeningExercise) -> Int {
        exercise.isContinuous ? window : answerWindow
    }

    /// Takes of one exercise at one speed, oldest first.
    static func takes(
        of exercise: ListeningExercise,
        speed: Double?,
        in records: [DrillTakeRecord]
    ) -> [DrillTakeRecord] {
        guard let speed else { return [] }
        return records
            .filter { $0.exercise == exercise }
            .filter { $0.speed.map { SpeedFormatter.equals($0, speed) } ?? false }
            .sorted { $0.date < $1.date }
    }

    /// Every speed an exercise has been taken at, most recently used first.
    static func speeds(of exercise: ListeningExercise, in records: [DrillTakeRecord]) -> [Double] {
        var seen: [Double] = []
        for record in records.sorted(by: { $0.date > $1.date }) where record.exercise == exercise {
            guard let speed = record.speed,
                  !seen.contains(where: { SpeedFormatter.equals($0, speed) }) else { continue }
            seen.append(speed)
        }
        return seen
    }

    static func comparison(for take: DrillTakeRecord, in records: [DrillTakeRecord]) -> DrillComparison {
        let earlier = takes(of: take.exercise, speed: take.speed, in: records)
            .filter { $0.id != take.id && $0.date <= take.date }
        let recent = earlier.suffix(window)
        let percents = recent.map(\.percent)
        guard recent.count == window, let low = percents.min(), let high = percents.max() else {
            return DrillComparison(
                standing: .tooFew,
                earlierCount: earlier.count,
                previous: earlier.last,
                range: nil,
                usualBiasMs: nil
            )
        }
        let standing: DrillComparison.Standing =
            take.percent > high ? .above : take.percent < low ? .below : .within
        return DrillComparison(
            standing: standing,
            earlierCount: earlier.count,
            previous: earlier.last,
            range: low...high,
            usualBiasMs: bias(of: Array(recent))
        )
    }

    /// Averages over the latest window. `takes` must be oldest first.
    static func summary(of takes: [DrillTakeRecord]) -> DrillSummary? {
        guard let exercise = takes.last?.exercise else { return nil }
        let recent = Array(takes.suffix(window(for: exercise)))
        return DrillSummary(
            count: recent.count,
            averagePercent: percent(mean(recent.map(\.headline))),
            biasMs: bias(of: recent),
            spreadMs: spread(of: recent)
        )
    }

    /// The latest block of takes against the block before it. `takes` must
    /// be oldest first.
    static func trend(of takes: [DrillTakeRecord]) -> DrillTrend {
        let size = window(for: takes.last?.exercise ?? .tapTheBeat)
        guard takes.count >= size * 2 else {
            return .notEnough(have: takes.count, need: size * 2)
        }
        let newer = takes.suffix(size).map(\.headline)
        let older = takes.dropLast(size).suffix(size).map(\.headline)
        let change = mean(newer) - mean(older)
        let error = ((variance(newer) + variance(older)) / Double(size)).squareRoot()
        let from = percent(mean(older))
        let to = percent(mean(newer))
        guard abs(change) >= max(minimumChange, requiredErrors * error) else {
            return .noClearChange(from: from, to: to)
        }
        return change > 0 ? .improving(from: from, to: to) : .slipping(from: from, to: to)
    }

    // MARK: - Arithmetic

    /// Mean offset across takes, weighted by hits so a take with two hits
    /// can't outvote one with thirty.
    private static func bias(of takes: [DrillTakeRecord]) -> Double? {
        weightedMean(takes) { $0.averageOffsetMs }
    }

    /// Typical within-take spread: the root of the hit-weighted variance.
    private static func spread(of takes: [DrillTakeRecord]) -> Double? {
        weightedMean(takes) { take in take.offsetSpreadMs.map { $0 * $0 } }?.squareRoot()
    }

    private static func weightedMean(
        _ takes: [DrillTakeRecord],
        _ value: (DrillTakeRecord) -> Double?
    ) -> Double? {
        var total = 0.0
        var weight = 0
        for take in takes {
            guard let value = value(take) else { continue }
            total += value * Double(take.hits)
            weight += take.hits
        }
        return weight > 0 ? total / Double(weight) : nil
    }

    private static func mean(_ values: [Double]) -> Double {
        values.isEmpty ? 0 : values.reduce(0, +) / Double(values.count)
    }

    private static func variance(_ values: [Double]) -> Double {
        guard values.count > 1 else { return 0 }
        let center = mean(values)
        return values.reduce(0) { $0 + ($1 - center) * ($1 - center) } / Double(values.count - 1)
    }
}
