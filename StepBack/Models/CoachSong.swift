import Foundation

/// The song's structure as the analyzer heard it, and how the coach judged
/// the dancing at each phrase change.
struct CoachSong: Codable, Equatable {
    struct Phrase: Codable, Equatable, Identifiable {
        var time: Double
        let kind: String
        /// Nil when the couple couldn't be seen well enough to say.
        let acknowledged: Bool?
        let response: String
        let timing: String
        let how: String

        var id: Double { time }

        var kindLabel: String {
            switch kind {
            case "start": "Song starts"
            case "section": "New section"
            case "energy drop": "Energy drops"
            case "build": "Build"
            case "break": "Break"
            default: "Phrase change"
            }
        }

        var verdict: String {
            guard let acknowledged else { return "Couldn't see" }
            guard acknowledged else { return "Not marked" }
            return ["Marked", Self.named(response), Self.named(timing).map { $0 == "on" ? "on time" : $0 }]
                .compactMap { $0 }
                .joined(separator: " · ")
        }

        private static func named(_ value: String) -> String? {
            value == "none" ? nil : value
        }
    }

    let bpm: Double
    let feel: String?
    var beats: [Double]
    /// Loudness at each beat, 0–1. Empty when it was never measured.
    var energy: [Double]
    var eights: [Double]
    var phrases: [Phrase]

    /// Marked phrase changes out of those the coach could see.
    var phraseScore: (marked: Int, seen: Int) {
        (phrases.filter { $0.acknowledged == true }.count, phrases.filter { $0.acknowledged != nil }.count)
    }

    /// The phrase playing at `time`; nil before the first one starts.
    func phrase(at time: Double) -> Phrase? {
        phrases.last { $0.time <= time }
    }

    /// Whole counts left until the next phrase change: 1 on the last count
    /// before it. Nil once the last change has passed.
    func countsToNextPhrase(at time: Double) -> Int? {
        guard bpm > 0, let next = phrases.first(where: { $0.time > time }) else { return nil }
        return Int(((next.time - time) * bpm / 60).rounded(.up))
    }

    /// True for the first two counts of a phrase, when marking it shows.
    func isPhraseChange(at time: Double) -> Bool {
        guard bpm > 0, let current = phrase(at: time) else { return false }
        return time - current.time < 120 / bpm
    }

    func shifted(onto timeline: CoachFeedbackMatcher.Timeline) -> CoachSong {
        func move(_ time: Double) -> Double? {
            CoachFeedbackMatcher.shift([time], onto: timeline).first
        }
        var song = self
        song.eights = eights.compactMap(move)
        song.phrases = phrases.compactMap { phrase in
            guard let time = move(phrase.time) else { return nil }
            var moved = phrase
            moved.time = time
            return moved
        }
        let kept = zip(beats, energy).compactMap { beat, level in move(beat).map { ($0, level) } }
        song.beats = kept.map(\.0)
        song.energy = kept.map(\.1)
        return song
    }
}

struct CoachMovement: Codable, Equatable {
    let count1: String?
    let rhythm: String?
    let body: String?
}

struct CoachStats: Codable, Equatable {
    struct Habit: Codable, Equatable {
        let label: String
        let count: Int
    }

    let stallSeconds: Double
    let openingSeconds: Double
    /// Problem areas by how many notes touch them, most first.
    let habits: [Habit]
}
