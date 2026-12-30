import Foundation

/// The file `wcs-analyzer/bench/export_stepback.py` writes. Kept as a file
/// rather than in the SwiftData store: it is re-exported wholesale after
/// every coaching run, so there is nothing here to migrate or merge.
struct CoachFeedbackFile: Codable, Equatable {
    static let supportedVersion = 1

    let version: Int
    let generated: String
    /// How often the coach credits moments that aren't phrase changes.
    var chanceRate: Double?
    let reports: [CoachReport]

    static func decode(_ data: Data) throws -> CoachFeedbackFile {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let file = try decoder.decode(CoachFeedbackFile.self, from: data)
        guard file.version <= supportedVersion else {
            throw CoachFeedbackError.newerVersion
        }
        return file
    }
}

enum CoachFeedbackError: Error, LocalizedError {
    case newerVersion

    var errorDescription: String? {
        switch self {
        case .newerVersion: "This feedback file needs a newer version of StepBack."
        }
    }
}

/// The coach's write-up of one video.
struct CoachReport: Codable, Equatable, Identifiable {
    struct Theme: Codable, Equatable {
        let title: String
        let detail: String
        /// Seconds into the video where the theme shows.
        let examples: [Double]
    }

    let id: String
    let title: String
    let result: String?
    /// Unix times the video may have been recorded at, best guess first.
    let recordedAt: [Double]
    let duration: Double
    /// Why this report may be unreliable, when the analyzer thought so.
    let caution: String?
    let summary: String
    let workOn: String
    let doingWell: [String]
    let themes: [Theme]
    let moments: [CoachMoment]
    // Optional so files exported before these existed still open.
    var song: CoachSong?
    var movement: CoachMovement?
    var patterns: [String]?
    var stats: CoachStats?
}

/// One stretch of the video the coach had something to say about.
struct CoachMoment: Codable, Equatable, Identifiable {
    enum Kind: String, Codable {
        case refine, keep, question

        /// An unfamiliar kind from a newer export reads as "worth a look"
        /// rather than failing the whole file.
        init(from decoder: Decoder) throws {
            let raw = try decoder.singleValueContainer().decode(String.self)
            self = Kind(rawValue: raw) ?? .question
        }
    }

    let id: String
    var start: Double
    var end: Double?
    let kind: Kind
    /// Whether the coach studied this stretch frame by frame.
    let closeLook: Bool
    let text: String
    let fix: String?
    let counts: String?
    /// What the coach saw frame by frame, on close looks.
    var steps: [Step]?

    struct Step: Codable, Equatable {
        var time: Double
        let count: String?
        let text: String
    }

    /// What to loop: a run-up before the moment, and long enough after it
    /// to see it land. Most notes cover under two seconds, which is too
    /// short to watch on its own.
    func loopRange(clipDuration: Double) -> ClosedRange<Double> {
        let to = end.map { max($0, start + 2) } ?? start + 4
        return Self.loopRange(from: start, to: to, clipDuration: clipDuration)
    }

    static func loopRange(from start: Double, to end: Double, clipDuration: Double) -> ClosedRange<Double> {
        let upper = min(end, clipDuration)
        let lower = max(0, min(start - 2, upper))
        return lower...upper
    }
}
