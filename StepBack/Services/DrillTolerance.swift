import Foundation

/// How close a tap has to land to count, adapted to how recent takes went.
///
/// Everyone starts with the most forgiving window. It tightens one notch
/// when recent takes are going well and eases one notch when they aren't.
///
/// The window isn't stored with each take, and doesn't need to be: it is
/// always worked out by replaying the saved takes in order, so the window a
/// past take was played at can be rebuilt from the takes before it.
///
/// Takes are matched by exercise *and* speed, for the reason given on
/// `DrillProgress`: a good run at half speed says little about full speed.
///
/// Find the One has no window — its answer is whichever beat is nearest —
/// so nothing here applies to it.
enum DrillTolerance {

    /// Half a beat either side. Any wider and a tap would be nearer to some
    /// other beat than to the one it was counted for.
    static let widestFraction = 0.5
    static let tightestFraction = 0.25
    /// Notches between the two.
    static let tightestLevel = 5

    /// Takes needed at one window before it can move. The middle one of the
    /// three decides, so a single great or awful take never moves it.
    static let takesPerDecision = 3
    static let caughtToTighten = 0.8
    /// Catching nearly everything isn't enough on its own: half a beat is so
    /// wide that random tapping gets caught. Most taps must be close, too.
    static let onTimeToTighten = 0.6
    static let caughtToEase = 0.5

    /// The window never gets narrower than a "good" tap. Below this, a tap
    /// the ratings call good would be a stray, and `headline` — which
    /// counts good taps — would depend on the window.
    static let floorSeconds = StepRating.goodLimitMs / 1_000

    // MARK: - Window

    /// The window for the next take, given every take saved so far.
    static func level(
        for exercise: ListeningExercise,
        speed: Double?,
        in records: [DrillTakeRecord]
    ) -> Int {
        guard exercise.isContinuous else { return 0 }
        return level(after: DrillProgress.takes(of: exercise, speed: speed, in: records))
    }

    /// `takes` must be of one exercise at one speed, oldest first.
    static func level(after takes: [DrillTakeRecord]) -> Int {
        var level = 0
        var block: [DrillTakeRecord] = []
        for take in takes {
            block = (block + [take]).suffix(takesPerDecision)
            guard block.count == takesPerDecision else { continue }
            let caught = median(block.map(\.caughtFraction))
            let onTime = median(block.map(\.headline))
            let next: Int
            if caught >= caughtToTighten, onTime >= onTimeToTighten {
                next = min(tightestLevel, level + 1)
            } else if caught <= caughtToEase {
                next = max(0, level - 1)
            } else {
                next = level
            }
            if next != level {
                level = next
                // The new window is judged only on takes played with it.
                block = []
            }
        }
        return level
    }

    static func fraction(atLevel level: Int) -> Double {
        let notches = Double(min(max(0, level), tightestLevel))
        return widestFraction - notches * (widestFraction - tightestFraction) / Double(tightestLevel)
    }

    /// The window in seconds of track time. The floor gives way to half a
    /// beat on the rare track fast enough for the two to cross.
    static func seconds(atLevel level: Int, bpm: Double) -> Double {
        let widest = PhraseGrid.toleranceSeconds(bpm: bpm, fractionOfBeat: widestFraction)
        let scaled = PhraseGrid.toleranceSeconds(bpm: bpm, fractionOfBeat: fraction(atLevel: level))
        return min(widest, max(scaled, floorSeconds))
    }

    // MARK: - Change

    /// A window that just moved, in seconds at the clip's tempo.
    struct Change: Equatable {
        let from: Double
        let to: Double

        var isTighter: Bool { to < from }
    }

    /// What `take` did to the window, or nil if it stayed put. Also nil when
    /// the notch moved but the floor hides it at this tempo.
    static func change(after take: DrillTakeRecord, in records: [DrillTakeRecord], bpm: Double) -> Change? {
        guard take.exercise.isContinuous, take.speed != nil else { return nil }
        let earlier = DrillProgress.takes(of: take.exercise, speed: take.speed, in: records)
            .filter { $0.id != take.id && $0.date <= take.date }
        let from = seconds(atLevel: level(after: earlier), bpm: bpm)
        let to = seconds(atLevel: level(after: earlier + [take]), bpm: bpm)
        guard abs(from - to) >= 0.001 else { return nil }
        return Change(from: from, to: to)
    }

    private static func median(_ values: [Double]) -> Double {
        let sorted = values.sorted()
        return sorted.isEmpty ? 0 : sorted[sorted.count / 2]
    }
}
