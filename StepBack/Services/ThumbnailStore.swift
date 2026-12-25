import Foundation
import UIKit

/// What a thumbnail can be rebuilt from, copied out of the clip so the work
/// can leave the main actor.
struct ThumbnailSource: Sendable, Equatable {
    let clipID: UUID
    let assetIdentifier: String
    var cloudAssetIdentifier: String?
    var originalFileName: String?
    var trimmedFileName: String?
}

enum ThumbnailStoreError: Error {
    /// The bytes aren't an image, or didn't read back as written.
    case unreadable
    /// The clip was deleted while its thumbnail was being saved.
    case clipDeleted
}

/// Clip thumbnails as files, one JPEG per clip named after `DanceClip.id`.
///
/// They used to sit in `DanceClip.thumbnailData`, which kept every clip's
/// JPEG in memory for as long as the Library was open. Reading and decoding
/// happen on this actor, off the main thread; only recently shown images
/// stay in memory.
///
/// Files are local to the device. A clip that arrives through iCloud has
/// none here, so its thumbnail is rebuilt from the video when first shown.
actor ThumbnailStore {
    typealias Regenerate = @Sendable (ThumbnailSource) async -> Data?

    static let shared = ThumbnailStore()

    /// `Documents/`, like `TrimStorage`: a thumbnail whose video has gone
    /// from Photos can't be rebuilt, so the OS mustn't reclaim it.
    static var defaultDirectory: URL {
        FileManager.default
            .urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Thumbnails", isDirectory: true)
    }

    private static let maxRegenerations = 3

    /// Room for two or three screens of the Library. Decoded, an image takes
    /// over ten times its JPEG, so a cache for the whole library would cost
    /// more than the store did.
    static let defaultCacheBytes = 8 * 1024 * 1024

    private let directory: URL
    private let cache: ThumbnailCache
    private let deleted = DeletedClips()
    private let regenerate: Regenerate

    private var activeRegenerations = 0
    private var regenerationQueue: [CheckedContinuation<Void, Never>] = []

    init(
        directory: URL = ThumbnailStore.defaultDirectory,
        cacheBytes: Int = ThumbnailStore.defaultCacheBytes,
        regenerate: @escaping Regenerate = { await ThumbnailRegenerator.jpeg(for: $0) }
    ) {
        self.directory = directory
        self.cache = ThumbnailCache(byteLimit: cacheBytes)
        self.regenerate = regenerate
    }

    nonisolated func fileURL(for clipID: UUID) -> URL {
        directory.appendingPathComponent("\(clipID.uuidString).jpg")
    }

    /// The image if it's in memory. Cheap enough for a view body.
    nonisolated func cachedImage(for clipID: UUID) -> UIImage? {
        cache[clipID]
    }

    // MARK: - Reading

    /// The clip's image from memory or disk; nil when there's no usable file.
    func storedImage(for clipID: UUID) -> UIImage? {
        if let cached = cache[clipID] { return cached }
        // A cell that scrolled past while waiting its turn needs nothing.
        guard !Task.isCancelled,
              let data = try? Data(contentsOf: fileURL(for: clipID))
        else { return nil }
        return decode(data, for: clipID)
    }

    /// Decodes image data that isn't in a file (yet) and remembers it.
    func decode(_ data: Data, for clipID: UUID) -> UIImage? {
        guard let image = Self.decoded(data) else { return nil }
        if !deleted.contains(clipID) { cache[clipID] = image }
        return image
    }

    /// Rebuilds a missing thumbnail from the clip's video and saves it. A
    /// few at a time: a library synced to a new phone has none at all.
    func regeneratedImage(from source: ThumbnailSource) async -> UIImage? {
        await acquireRegenerationSlot()
        defer { releaseRegenerationSlot() }
        guard !Task.isCancelled, !deleted.contains(source.clipID) else { return nil }
        // The same clip may be on screen twice; the other may have done it.
        if let image = storedImage(for: source.clipID) { return image }
        guard let data = await regenerate(source) else { return nil }
        try? write(data, for: source.clipID)
        return decode(data, for: source.clipID)
    }

    private func acquireRegenerationSlot() async {
        if activeRegenerations < Self.maxRegenerations {
            activeRegenerations += 1
        } else {
            // The slot is handed over by whoever releases it.
            await withCheckedContinuation { regenerationQueue.append($0) }
        }
    }

    private func releaseRegenerationSlot() {
        if regenerationQueue.isEmpty {
            activeRegenerations -= 1
        } else {
            regenerationQueue.removeFirst().resume()
        }
    }

    // MARK: - Writing

    /// Saves a thumbnail. Returns only once the bytes are flushed to disk
    /// and have been read back as an image, so the caller can drop its copy.
    func write(_ data: Data, for clipID: UUID) throws {
        guard !deleted.contains(clipID) else { throw ThumbnailStoreError.clipDeleted }
        guard Self.isReadable(data) else { throw ThumbnailStoreError.unreadable }

        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = fileURL(for: clipID)
        try data.write(to: url, options: .atomic)
        let handle = try FileHandle(forUpdating: url)
        defer { try? handle.close() }
        try handle.synchronize()

        guard try Data(contentsOf: url) == data else { throw ThumbnailStoreError.unreadable }
        cache.remove(clipID)

        // `delete` doesn't wait for the actor, so it can land mid-write.
        if deleted.contains(clipID) {
            try? FileManager.default.removeItem(at: url)
            throw ThumbnailStoreError.clipDeleted
        }
    }

    /// Saves a new clip's thumbnail. Returns the data back if it couldn't be
    /// saved, for the clip to hold until `ThumbnailMigration` tries again.
    func save(_ data: Data?, for clipID: UUID) -> Data? {
        guard let data else { return nil }
        do {
            try write(data, for: clipID)
            return nil
        } catch {
            return data
        }
    }

    // MARK: - Deleting

    /// Removes a deleted clip's thumbnail. Work already under way for the
    /// clip won't bring the file back.
    nonisolated func delete(for clipID: UUID) {
        deleted.insert(clipID)
        cache.remove(clipID)
        try? FileManager.default.removeItem(at: fileURL(for: clipID))
    }

    // MARK: - Decoding

    private static func isReadable(_ data: Data) -> Bool {
        decoded(data) != nil
    }

    /// Fully decoded, so drawing it costs the main thread nothing.
    private static func decoded(_ data: Data) -> UIImage? {
        UIImage(data: data)?.preparingForDisplay()
    }
}

// MARK: - Shared state

/// Decoded images, bounded by the memory they take. `NSCache` is thread-safe
/// and also empties itself under memory pressure.
private final class ThumbnailCache: @unchecked Sendable {
    private let images = NSCache<NSUUID, UIImage>()

    init(byteLimit: Int) {
        images.totalCostLimit = byteLimit
    }

    subscript(clipID: UUID) -> UIImage? {
        get { images.object(forKey: clipID as NSUUID) }
        set {
            guard let newValue else { return remove(clipID) }
            let bytes = newValue.cgImage.map { $0.bytesPerRow * $0.height } ?? 0
            images.setObject(newValue, forKey: clipID as NSUUID, cost: bytes)
        }
    }

    func remove(_ clipID: UUID) {
        images.removeObject(forKey: clipID as NSUUID)
    }
}

/// Clips deleted this session.
private final class DeletedClips: @unchecked Sendable {
    private let lock = NSLock()
    private var ids: Set<UUID> = []

    func insert(_ clipID: UUID) {
        lock.withLock { _ = ids.insert(clipID) }
    }

    func contains(_ clipID: UUID) -> Bool {
        lock.withLock { ids.contains(clipID) }
    }
}

// MARK: - Clips

extension ThumbnailStore {

    /// The clip's thumbnail from wherever it can be had: memory, its file,
    /// data still in the store, or the video itself.
    @MainActor
    func image(for clip: DanceClip) async -> UIImage? {
        // A deleted clip's properties can't be read. Checked again after each
        // wait, as it may have been deleted in the meantime.
        guard !clip.isGone else { return nil }
        let clipID = clip.id
        if let image = await storedImage(for: clipID) { return image }
        guard !Task.isCancelled, !clip.isGone else { return nil }
        if let data = clip.thumbnailData, let image = await decode(data, for: clipID) {
            return image
        }
        guard !Task.isCancelled, !clip.isGone else { return nil }
        return await regeneratedImage(from: ThumbnailSource(
            clipID: clipID,
            assetIdentifier: clip.assetIdentifier,
            cloudAssetIdentifier: clip.cloudAssetIdentifier,
            originalFileName: clip.originalFileName,
            trimmedFileName: clip.trimmedFileName
        ))
    }
}
