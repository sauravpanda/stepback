import Foundation
import SwiftData

/// A practice routine: patterns from any number of clips, in a chosen order.
@Model
final class Playlist: Equatable, Hashable {
    var id: UUID = UUID()
    var title: String = ""
    var dateAdded: Date = Date()

    @Relationship(deleteRule: .cascade, inverse: \PlaylistItem.playlist)
    var itemsStorage: [PlaylistItem]?

    /// In no particular order; the store doesn't keep one. Sort by
    /// `orderIndex` to read the routine.
    var items: [PlaylistItem] {
        get { itemsStorage ?? [] }
        set { itemsStorage = newValue }
    }

    init(id: UUID = UUID(), title: String, dateAdded: Date = Date()) {
        self.id = id
        self.title = title
        self.dateAdded = dateAdded
    }

    static func == (lhs: Playlist, rhs: Playlist) -> Bool {
        lhs.id == rhs.id
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }
}

/// One step of a `Playlist`. The same pattern may appear more than once.
///
/// Deleting the pattern or its clip deletes the item: there is nothing left
/// to play, and a routine full of dead rows is worse than a shorter one.
/// Both links are still optional, as CloudKit requires, and can be nil for
/// a while when synced records arrive out of order, so readers have to skip
/// an item whose segment or clip is missing rather than assume either.
@Model
final class PlaylistItem: Equatable, Hashable {
    var id: UUID = UUID()
    var orderIndex: Int = 0
    var dateAdded: Date = Date()

    var playlist: Playlist?
    var segment: ClipSegment?
    /// The segment's parent clip.
    var clip: DanceClip?

    init(
        id: UUID = UUID(),
        orderIndex: Int = 0,
        dateAdded: Date = Date(),
        playlist: Playlist? = nil,
        segment: ClipSegment? = nil
    ) {
        self.id = id
        self.orderIndex = orderIndex
        self.dateAdded = dateAdded
        self.playlist = playlist
        self.segment = segment
        self.clip = segment?.clip
    }

    static func == (lhs: PlaylistItem, rhs: PlaylistItem) -> Bool {
        lhs.id == rhs.id
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }
}
