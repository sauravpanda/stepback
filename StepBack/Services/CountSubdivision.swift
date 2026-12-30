import Foundation

/// How finely to count the beat out loud.
///
/// Dancers don't only count "1 2 3 4" — a triple step lives on "1 & 2", a
/// swung feel on "1 trip let", and tight footwork on "1 e & a". The count
/// lane and the metronome both read this, so choosing a subdivision
/// changes what you see *and* what you hear. The big counter deliberately
/// does not: it stays on the beat number.
///
/// `swung` is the WCS triple: the beat splits in three like `triplet`, but
/// the middle third is silent, so what you hear and step is "1 . a 2" —
/// a long step, then a short late "a" pulled toward the next beat. Its whole
/// point is to stop the "a" drifting forward onto a straight "&".
///
/// `eighth` and `swung` are counted in twos; see `CountPhrasing`.
enum CountSubdivision: String, CaseIterable, Identifiable {
    case quarter
    case eighth
    case swung
    case triplet
    case sixteenth

    var id: String {
        rawValue
    }

    /// Clicks per beat.
    var perBeat: Int {
        switch self {
        case .quarter: 1
        case .eighth: 2
        case .swung, .triplet: 3
        case .sixteenth: 4
        }
    }

    /// Whether this count is one danced in twos, so that `CountPhrasing`
    /// makes a difference to it.
    var isPaired: Bool {
        switch self {
        case .eighth, .swung: true
        case .quarter, .triplet, .sixteenth: false
        }
    }

    /// Menu label, written the way it is counted.
    func label(_ phrasing: CountPhrasing = .pairs) -> String {
        switch self {
        case .quarter: "1 2 3 4"
        case .eighth: phrasing == .pairs ? "1 & 2  3 & 4" : "1 & 2 &"
        case .swung: phrasing == .pairs ? "1 & a 2  3 & a 4" : "1 (&) a 2"
        case .triplet: "1 trip let"
        case .sixteenth: "1 e & a"
        }
    }

    /// Slots that are counted in time but neither clicked nor stepped.
    var silentSlots: Set<Int> {
        self == .swung ? [1] : []
    }

    /// The slot a triple step lands on between beats, if this count has one.
    var stepSlot: Int? {
        self == .swung ? 2 : nil
    }

    /// Whether anything sounds on `slot` of the beat `beatsFromOne` beats
    /// after (or, negative, before) a "1". Slot 0 is the beat itself. With
    /// no "1" to count from (nil) there is no telling odd from even, so
    /// every beat is subdivided rather than half of them at a guess.
    ///
    /// The click and the count lane both ask this, so what is heard and
    /// what is drawn can't disagree.
    func isAudible(slot: Int, beatsFromOne: Int?, phrasing: CountPhrasing) -> Bool {
        if slot == 0 { return true }
        if silentSlots.contains(slot) { return false }
        guard isPaired, phrasing == .pairs, let beatsFromOne else { return true }
        // An even distance from the 1 is an odd count: 1, 3, 5 or 7.
        return beatsFromOne.isMultiple(of: 2)
    }

    /// What subdivision slot `slot` is called — "e", "&", "a", "trip",
    /// "let". Nil for the beat itself (that's spoken as its number) and for
    /// slots this count doesn't have.
    func syllable(at slot: Int) -> String? {
        let names: [String] = switch self {
        case .quarter: []
        case .eighth: ["&"]
        case .swung: ["&", "a"]
        case .triplet: ["trip", "let"]
        case .sixteenth: ["e", "&", "a"]
        }
        guard slot >= 1, slot <= names.count else { return nil }
        return names[slot - 1]
    }
}

/// Which beats a paired count subdivides. The other counts ignore it.
enum CountPhrasing {
    /// "1 & 2, 3 & 4": counted in twos, the way a triple step is danced.
    /// The "&" or "a" only leads from an odd count into the even one, and
    /// nothing falls between 2 and 3, 4 and 5, 6 and 7, or 8 and 1.
    case pairs
    /// "1 & 2 & 3 &": the same after every beat, which says nothing about
    /// where the 1 is. Only for when that isn't known, or is the question.
    case everyBeat

    /// How a song is counted. `drill` is the one open, if any: the pairs
    /// tell odd counts from even, which would help answer a drill that
    /// hides the count and scores you on finding it.
    static func forSong(hasOne: Bool, drill: ListeningExercise?) -> CountPhrasing {
        hasOne && drill?.hidesCount != true ? .pairs : .everyBeat
    }
}

/// The clicks to mix for a subdivision, with each one's tier.
struct ClickPlan: Equatable {
    var times: [Double] = []
    var downbeats: Set<Int> = []
    var subdivisions: Set<Int> = []
}

extension PhraseGrid {

    /// Expands a beat grid so it has `perBeat` evenly spaced points inside
    /// every beat. Used to click the subdivisions, not to replace the stored
    /// grid — drills and step timing keep scoring against real beats.
    ///
    /// The final beat contributes only itself: with no following beat there
    /// is no interval to subdivide.
    static func subdivide(beatTimes: [Double], perBeat: Int) -> [Double] {
        guard perBeat > 1, beatTimes.count >= 2 else { return beatTimes }
        var result: [Double] = []
        result.reserveCapacity(beatTimes.count * perBeat)
        for index in 0..<(beatTimes.count - 1) {
            let start = beatTimes[index]
            let step = (beatTimes[index + 1] - start) / Double(perBeat)
            result.append(start)
            for slot in 1..<perBeat {
                result.append(start + step * Double(slot))
            }
        }
        if let last = beatTimes.last {
            result.append(last)
        }
        return result
    }

    /// Lays out the metronome for `subdivision`: every slot of every beat
    /// except the silent ones, with downbeats every `beatsPerMeasure` beats
    /// counted from the beat nearest `anchor`.
    ///
    /// The anchor is also what makes a count odd or even, so it has to be a
    /// "1". It goes to the nearest *beat*, as the count lane's does: a "1"
    /// tapped by ear can fall closer to an "&" than to the beat it meant.
    ///
    /// Silent slots are dropped *after* tiers are assigned, so removing them
    /// can't shift which click counts as the downbeat.
    static func clickPlan(
        beatTimes: [Double],
        subdivision: CountSubdivision,
        anchor: Double?,
        beatsPerMeasure: Int,
        phrasing: CountPhrasing = .pairs
    ) -> ClickPlan {
        let perBeat = subdivision.perBeat
        let slots = subdivide(beatTimes: beatTimes, perBeat: perBeat)
        let measureStride = max(1, beatsPerMeasure) * perBeat
        let anchorIndex = (BeatGrid.nearestBeatIndex(to: anchor ?? 0, in: beatTimes) ?? 0) * perBeat

        var plan = ClickPlan()
        for (index, time) in slots.enumerated() {
            // Swift's % keeps the dividend's sign; fold it back into 0..<n
            // so slots before the anchor are classified the same way.
            let offset = index - anchorIndex
            let slot = ((offset % perBeat) + perBeat) % perBeat
            let beatsFromOne = anchor == nil ? nil : (offset - slot) / perBeat
            guard subdivision.isAudible(slot: slot, beatsFromOne: beatsFromOne, phrasing: phrasing) else { continue }
            let clickIndex = plan.times.count
            plan.times.append(time)
            if slot != 0 {
                plan.subdivisions.insert(clickIndex)
            } else if offset % measureStride == 0 {
                plan.downbeats.insert(clickIndex)
            }
        }
        return plan
    }
}
