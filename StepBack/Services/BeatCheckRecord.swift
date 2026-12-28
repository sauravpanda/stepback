import Foundation

// MARK: - Saving an analysis

extension DanceClip {

    /// Writes a detector result onto the clip. The player and "Check all my
    /// clips" both save through here.
    ///
    /// The anchor and its score are only filled in when there isn't an
    /// anchor already: a downbeat the user placed by hand always outranks
    /// the estimate, and the score describes the estimate alone.
    func applyBeatAnalysis(_ analysis: BeatAnalysis) {
        bpm = analysis.bpm
        setBeatTimes(analysis.beatTimes)
        if firstDownbeatSeconds == nil {
            firstDownbeatSeconds = analysis.downbeatSeconds
            phraseConfidence = analysis.phraseConfidence
        }
    }

    /// How far to trust the clip's "1". A trim or "clear" can take the 1 away
    /// and leave its score behind; that score no longer describes anything.
    var phraseStanding: PhraseConfidence {
        firstDownbeatSeconds == nil ? .notChecked : PhraseConfidence(score: phraseConfidence)
    }

    /// Changes whenever something the check depends on does, so a stored
    /// note stops applying once the clip has been edited.
    var beatCheckSignature: String {
        [
            bpm.map { "\($0)" } ?? "-",
            firstDownbeatSeconds.map { "\($0)" } ?? "-",
            "\(beatTimesData?.count ?? 0)",
            trimmedFileName ?? "-"
        ].joined(separator: "|")
    }
}

// MARK: - Whose 1 is it?

/// How a clip's stored grid compares with what the detector finds now.
///
/// The store doesn't say who placed a "1", but the detector is repeatable:
/// run it again and an untouched clip gives the identical answer. So a
/// matching clip can be scored without changing anything, and one whose
/// beats match but whose 1 doesn't was moved by hand. When the beats
/// themselves differ there is no telling: the tempo may have been halved or
/// doubled by hand, the clip trimmed, or the grid made by an older detector.
enum BeatGridMatch: Equatable {
    case same
    case movedOne
    case differentBeats

    /// Slack for a decoder that rounds differently after an iOS update. Far
    /// less than a beat, and less than anyone could tap on purpose.
    static let tolerance = 0.005

    init(beatTimes: [Double], anchor: Double?, analysis: BeatAnalysis) {
        guard beatTimes.count == analysis.beatTimes.count,
              zip(beatTimes, analysis.beatTimes).allSatisfy({ abs($0 - $1) <= Self.tolerance })
        else {
            self = .differentBeats
            return
        }
        // No anchor means there is no 1 to protect.
        guard let anchor, let found = analysis.downbeatSeconds else {
            self = .same
            return
        }
        self = abs(anchor - found) <= Self.tolerance ? .same : .movedOne
    }

    /// Whether `anchor` can only have come from "tap on 1". The detector and
    /// the phrase arrows both put it exactly on a beat; a tap lands between.
    static func isTapped(anchor: Double?, beatTimes: [Double]) -> Bool {
        guard let anchor else { return false }
        return !beatTimes.contains { abs($0 - anchor) < 1e-6 }
    }
}

// MARK: - Notes

/// Why a clip came out of the check without a score.
enum BeatCheckNote: String, Codable, CaseIterable {
    /// The user set this 1. Never replaced from here.
    case setByHand
    /// The stored beats aren't the detector's, and nothing says whose they are.
    case different
    case inCloud
    case missing
    case noAccess
    case noSound
    case noBeat
    case failed

    /// Checking again would give the same answer, so a later run skips it.
    var isSettled: Bool {
        switch self {
        case .setByHand, .different, .noSound, .noBeat: true
        case .inCloud, .missing, .noAccess, .failed: false
        }
    }
}

/// The notes, kept in a small file so that a stopped check carries on where
/// it left off. A file rather than a model property: it describes this
/// device's last look at a clip, and needs no change to the store.
struct BeatCheckLog {

    private struct Entry: Codable {
        let note: BeatCheckNote
        let signature: String
    }

    static var defaultURL: URL {
        URL.applicationSupportDirectory.appending(path: "BeatChecks.json")
    }

    private let url: URL
    private var entries: [String: Entry]

    init(url: URL = Self.defaultURL) {
        self.url = url
        entries = (try? Data(contentsOf: url))
            .flatMap { try? JSONDecoder().decode([String: Entry].self, from: $0) } ?? [:]
    }

    /// Nil once the clip has a score, or has been edited since the note.
    func note(for clip: DanceClip) -> BeatCheckNote? {
        guard let entry = entries[clip.id.uuidString],
              clip.phraseStanding == .notChecked,
              entry.signature == clip.beatCheckSignature
        else { return nil }
        return entry.note
    }

    mutating func set(_ note: BeatCheckNote?, for clip: DanceClip) {
        let key = clip.id.uuidString
        guard note != nil || entries[key] != nil else { return }
        entries[key] = note.map { Entry(note: $0, signature: clip.beatCheckSignature) }
        // Losing the file only costs a repeat check, so a failed write is let go.
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(entries).write(to: url, options: .atomic)
    }
}

// MARK: - Summary

/// Where the whole library stands, for the Listen list.
struct BeatCheckSummary {
    private(set) var counts: [PhraseConfidence: Int] = [:]
    private(set) var noted: [BeatCheckNote: [DanceClip]] = [:]
    /// What a check would go through, in list order.
    private(set) var toCheck: [DanceClip] = []
    /// The part of `toCheck` that has no beat grid at all.
    private(set) var withoutGrid: [DanceClip] = []

    init(clips: [DanceClip], log: BeatCheckLog) {
        for clip in clips {
            let standing = clip.phraseStanding
            counts[standing, default: 0] += 1
            guard standing == .notChecked else { continue }
            let note = log.note(for: clip)
            if let note { noted[note, default: []].append(clip) }
            guard note?.isSettled != true else { continue }
            toCheck.append(clip)
            if !clip.hasBeatAnalysis { withoutGrid.append(clip) }
        }
    }
}
