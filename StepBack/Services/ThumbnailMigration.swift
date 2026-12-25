import Foundation
import SwiftData

extension DanceClip {
    /// Deleted, or on its way out. Its stored properties mustn't be read.
    var isGone: Bool { isDeleted || modelContext == nil }
}

/// Moves thumbnails out of `DanceClip.thumbnailData` and into files.
///
/// A clip's data is cleared only after `ThumbnailStore.write` has confirmed
/// the file, so stopping at any point leaves every image in at least one
/// place, and the next launch carries on with whatever still has data. That
/// also covers clips an older version of the app syncs in.
///
/// Runs on the main context rather than a second one, so its saves can't
/// conflict with edits the user is making to the same clips.
@MainActor
enum ThumbnailMigration {

    /// Returns how many thumbnails were moved.
    @discardableResult
    static func run(
        in context: ModelContext,
        store: ThumbnailStore = .shared,
        batchSize: Int = 25
    ) async -> Int {
        let descriptor = FetchDescriptor<DanceClip>(
            predicate: #Predicate { $0.thumbnailData != nil }
        )
        guard let pending = try? context.fetchIdentifiers(descriptor) else { return 0 }

        var moved = 0
        for identifier in pending {
            guard !Task.isCancelled else { break }
            if await move(identifier, in: context, to: store) {
                moved += 1
                // Each save redraws the Library, so not one per clip.
                if moved.isMultiple(of: batchSize) { try? context.save() }
            }
        }
        if moved > 0 { try? context.save() }
        return moved
    }

    private static func move(
        _ identifier: PersistentIdentifier,
        in context: ModelContext,
        to store: ThumbnailStore
    ) async -> Bool {
        var descriptor = FetchDescriptor<DanceClip>(
            predicate: #Predicate { $0.persistentModelID == identifier }
        )
        descriptor.fetchLimit = 1
        guard let clip = try? context.fetch(descriptor).first,
              let data = clip.thumbnailData
        else { return false }

        do {
            try await store.write(data, for: clip.id)
        } catch {
            return false
        }
        // The user, or iCloud, may have got to the clip during the write.
        guard !clip.isGone, clip.thumbnailData == data else { return false }
        clip.thumbnailData = nil
        return true
    }
}
