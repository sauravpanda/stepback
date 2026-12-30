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
/// point is to stop the "a" drifting forward onto a straight "&". Which
/// beats get that "a" is up to `SwingPhrasing`.
///
/// `pairedEighth` is the same triple danced straight: "1 & 2, 3 & 4", with
/// the "&" exactly halfway and nothing between 2 and 3. It is always counted
/// in twos; an "&" after every beat is what `eighth` is.
enum CountSubdivision: String, CaseIterable, Identifiable {
    case quarter
    case eighth
    case pairedEighth
    case swung
    case triplet
    case sixteenth

    var id: String {
        rawValue
    }

    /// The counts to offer where the swing is phrased by `phrasing`. The
    /// straight triple only belongs beside one counted in twos.
    static func options(for phrasing: SwingPhrasing) -> [CountSubdivision] {
        allCases.filter { $0 != .pairedEighth || phrasing == .pairs }
    }

    /// Clicks per beat.
    var perBeat: Int {
        switch self {
        case .quarter: 1
        case .eighth, .pairedEighth: 2
        case .swung, .triplet: 3
        case .sixteenth: 4
        }
    }

    /// Menu label, written the way it is counted.
    var label: String {
        switch self {
        case .quarter: "1 2 3 4"
        case .eighth: "1 & 2 &"
        case .pairedEighth: "1 & 2  3 & 4"
        case .swung: "1 (&) a 2"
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
        switch self {
        case .pairedEighth: 1
        case .swung: 2
        case .quarter, .eighth, .triplet, .sixteenth: nil
        }
    }

    /// Menu label for a count phrased by `phrasing`.
    func label(_ phrasing: SwingPhrasing) -> String {
        self == .swung && phrasing == .pairs ? "1 & a 2  3 & a 4" : label
    }

    /// Whether anything sounds on `slot` of the beat `beatsFromOne` beats
    /// after (or, negative, before) a "1". Slot 0 is the beat itself.
    ///
    /// The click and the count lane both ask this, so what is heard and
    /// what is drawn can't disagree.
    func isAudible(slot: Int, beatsFromOne: Int, phrasing: SwingPhrasing) -> Bool {
        if slot == 0 { return true }
        if silentSlots.contains(slot) { return false }
        guard self == .pairedEighth || (self == .swung && phrasing == .pairs) else { return true }
        // An even distance from the 1 is an odd count: 1, 3, 5 or 7.
        return beatsFromOne.isMultiple(of: 2)
    }

    /// What subdivision slot `slot` is called — "e", "&", "a", "trip",
    /// "let". Nil for the beat itself (that's spoken as its number) and for
    /// slots this count doesn't have.
    func syllable(at slot: Int) -> String? {
        let names: [String] = switch self {
        case .quarter: []
        case .eighth, .pairedEighth: ["&"]
        case .swung: ["&", "a"]
        case .triplet: ["trip", "let"]
        case .sixteenth: ["e", "&", "a"]
        }
        guard slot >= 1, slot <= names.count else { return nil }
        return names[slot - 1]
    }
}

/// Which beats the swung count subdivides. The other counts sound the same
/// either way.
enum SwingPhrasing {
    /// "1 a 2 a 3 a": an "a" after every beat.
    case everyBeat
    /// "1 & a 2, 3 & a 4": counted in twos, the way a triple step is
    /// danced. The "a" only leads from an odd count into the even one, and
    /// nothing falls between 2 and 3, 4 and 5, 6 and 7, or 8 and 1.
    case pairs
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
    /// counted from the click nearest `anchor`.
    ///
    /// With `.pairs` phrasing the anchor is also what makes a count odd or
    /// even, so it has to be a beat counted "1".
    ///
    /// Silent slots are dropped *after* tiers are assigned, so removing them
    /// can't shift which click counts as the downbeat.
    static func clickPlan(
        beatTimes: [Double],
        subdivision: CountSubdivision,
        anchor: Double?,
        beatsPerMeasure: Int,
        phrasing: SwingPhrasing = .everyBeat
    ) -> ClickPlan {
        let perBeat = subdivision.perBeat
        let slots = subdivide(beatTimes: beatTimes, perBeat: perBeat)
        let measureStride = max(1, beatsPerMeasure) * perBeat
        let anchorIndex = BeatGrid.nearestBeatIndex(to: anchor ?? 0, in: slots) ?? 0

        var plan = ClickPlan()
        for (index, time) in slots.enumerated() {
            // Swift's % keeps the dividend's sign; fold it back into 0..<n
            // so slots before the anchor are classified the same way.
            let offset = index - anchorIndex
            let slot = ((offset % perBeat) + perBeat) % perBeat
            let beatsFromOne = (offset - slot) / perBeat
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
