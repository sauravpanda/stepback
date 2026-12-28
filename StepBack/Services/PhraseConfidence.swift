import Foundation

/// How far to trust the detected "1" and phrase start, in the words the
/// Listen player uses.
///
/// The formula was fitted on 700 synthetic songs with known phrase starts,
/// clear through to hopeless, and checked on 1,400 fresh ones: "sure"
/// was right 96% of the time, "fairly sure" 71% and "unsure" 31%. Real
/// recordings are not synthetic ones: treat the order as solid and the
/// percentages as a guide.
///
/// Its blind spot is a song that phrases steadily and then slips — an extra
/// 16 beats of bridge, say. No single anchor is right for one of those.
enum PhraseConfidence: Equatable {
    case sure
    case fairlySure
    case unsure
    /// Nobody has scored this anchor: the clip was analysed before scores
    /// were kept, or the "1" has been moved by hand since.
    case notChecked

    static let sureThreshold = 0.85
    static let fairlySureThreshold = 0.6

    /// `score` is the stored 0...1 value; nil means it was never measured,
    /// which is not the same as a low score and must not be shown as one.
    init(score: Double?) {
        guard let score, score.isFinite else {
            self = .notChecked
            return
        }
        switch score {
        case Self.sureThreshold...: self = .sure
        case Self.fairlySureThreshold...: self = .fairlySure
        default: self = .unsure
        }
    }

    // MARK: - Scoring

    /// Chance, 0...1, that beats `anchor`, `anchor + 32`, ... are where the
    /// phrases start, judged from the texture-change `peaks`.
    ///
    /// The obvious number — how far the winning 8-count beat the other
    /// three in the final vote — does not work. One stray change with no
    /// competition scores a perfect 1.0, and songs scoring that were right
    /// one time in three. Two better questions, combined by a logistic fit:
    ///
    /// - *Does anywhere else explain the music as well?* The margin over
    ///   the best rival among all 32 positions, not just the last four.
    /// - *Does it keep happening?* A change every 32 beats is phrasing; a
    ///   change once is an event. Without a repeat the score is held below
    ///   "sure" whatever the margin.
    static func score(peaks: [Double], anchor: Int, phraseLength: Int) -> Double {
        guard phraseLength > 1, anchor >= 0, peaks.count >= phraseLength else { return 0 }
        let totals = PhraseAnchor.vote(
            peaks: peaks, base: anchor, step: 1, candidates: phraseLength, stride: phraseLength
        ).scores
        guard let chosen = totals.first, chosen > 0 else { return 0 }
        let rival = totals.dropFirst().max() ?? 0
        guard chosen > rival else { return 0 }

        let margin = (chosen - rival) / chosen
        let repeats = stride(from: anchor % phraseLength, to: peaks.count, by: phraseLength)
            .filter { peaks[$0] > 0 }
            .count
        let repetition = 1 - 1 / Double(repeats + 1)
        let score = 1 / (1 + exp(3.5 - 4.2 * margin - 2.7 * repetition))
        return repeats > 1 ? score : min(score, sureThreshold - 0.01)
    }
}
