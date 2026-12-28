import Foundation
import SwiftData

/// Changes to a routine. Each one leaves `orderIndex` running 0, 1, 2… so
/// the next change has a clean order to work from.
extension Playlist {

    /// The routine in playing order. Dates and ids break ties, so two
    /// devices that added a step at the same position still agree.
    var orderedItems: [PlaylistItem] {
        items
            .filter { !$0.isDeleted }
            .sorted {
                ($0.orderIndex, $0.dateAdded, $0.id.uuidString)
                    < ($1.orderIndex, $1.dateAdded, $1.id.uuidString)
            }
    }

    /// The steps that can be played, in order.
    var steps: [PlaylistStep] {
        orderedItems.compactMap(PlaylistStep.init)
    }

    /// Adds patterns to the end, in the order given.
    func append(_ segments: [ClipSegment], in context: ModelContext) {
        let existing = orderedItems
        renumber(existing)
        for (offset, segment) in segments.enumerated() {
            context.insert(
                PlaylistItem(orderIndex: existing.count + offset, playlist: self, segment: segment)
            )
        }
    }

    /// Reorders the way `List.onMove` describes it: `destination` is a
    /// position in the list as it was before the move.
    func moveItems(from source: IndexSet, to destination: Int) {
        let ordered = orderedItems
        let moving = source.map { ordered[$0] }
        var result = ordered.enumerated().filter { !source.contains($0.offset) }.map(\.element)
        let insertion = destination - source.filter { $0 < destination }.count
        result.insert(contentsOf: moving, at: insertion)
        renumber(result)
    }

    func removeItems(at offsets: IndexSet, in context: ModelContext) {
        let ordered = orderedItems
        for offset in offsets {
            context.delete(ordered[offset])
        }
        renumber(ordered.enumerated().filter { !offsets.contains($0.offset) }.map(\.element))
    }

    private func renumber(_ ordered: [PlaylistItem]) {
        for (index, item) in ordered.enumerated() where item.orderIndex != index {
            item.orderIndex = index
        }
    }
}

extension Playlist {
    /// The name to save for what was typed.
    static func title(from typed: String) -> String {
        let trimmed = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "Playlist" : trimmed
    }
}

enum PlaylistFormatter {
    /// "3 patterns · 1m", with the time it takes at each pattern's own speed.
    static func summary(itemCount: Int, steps: [PlaylistStep]) -> String {
        let count = "\(itemCount) pattern\(itemCount == 1 ? "" : "s")"
        let seconds = steps.reduce(0) { $0 + ($1.endSeconds - $1.startSeconds) / $1.speed }
        return [count, LibraryFormatter.totalDuration(seconds)]
            .compactMap { $0 }
            .joined(separator: " · ")
    }

    /// "4s" at full speed, "4s at 0.5×" otherwise.
    static func timing(_ seconds: Double, speed: Double) -> String {
        let length = LibraryFormatter.totalDuration(seconds) ?? "under 1s"
        return SpeedFormatter.equals(speed, 1) ? length : "\(length) at \(SpeedFormatter.pill(speed))"
    }
}
