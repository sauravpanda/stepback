import Foundation

/// The text typed into the Library's search field, ready to match clips.
///
/// Every word has to turn up somewhere in the clip's title, notes or album
/// names, but not all in the same place: "blues whip" finds a whip filed
/// under Blues. Case and accents never matter.
struct LibrarySearch: Equatable {
    /// The words to find. Empty when nothing has been typed but spaces, in
    /// which case everything matches.
    let terms: [String]

    init(_ query: String) {
        terms = Self.straighteningQuotes(query)
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
    }

    /// Whether there is anything to narrow the library by.
    var isActive: Bool { !terms.isEmpty }

    func matches(_ clip: DanceClip) -> Bool {
        // Checked before the fields are gathered so an idle search field
        // doesn't load every clip's albums.
        guard isActive else { return true }
        return matches(fields: [clip.title, clip.notes] + clip.tags.map(\.name))
    }

    func matches(fields: [String]) -> Bool {
        let fields = fields.map(Self.straighteningQuotes)
        return terms.allSatisfy { term in
            fields.contains { field in
                field.range(of: term, options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive]) != nil
            }
        }
    }

    /// The iOS keyboard types a curly apostrophe where a file name has a
    /// straight one, so "it's" has to find both.
    private static func straighteningQuotes(_ text: String) -> String {
        text.replacingOccurrences(of: "\u{2019}", with: "'")
    }
}
