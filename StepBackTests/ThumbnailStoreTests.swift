@testable import StepBack
import SwiftData
import UIKit
import XCTest

@MainActor
final class ThumbnailStoreTests: ThumbnailTestCase {

    // MARK: - Write and read

    func testDefaultDirectoryIsUnderDocuments() {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        XCTAssertEqual(ThumbnailStore.defaultDirectory.deletingLastPathComponent().path, documents.path)
    }

    func testWriteKeepsTheExactBytesInAFileNamedAfterTheClip() async throws {
        let store = makeStore()
        let clipID = UUID()
        let data = try jpeg()

        try await store.write(data, for: clipID)

        XCTAssertEqual(try Data(contentsOf: directory.appendingPathComponent("\(clipID.uuidString).jpg")), data)
    }

    func testReadComesFromDiskThenMemory() async throws {
        let clipID = UUID()
        try await makeStore().write(jpeg(width: 64), for: clipID)

        let store = makeStore()
        XCTAssertNil(store.cachedImage(for: clipID), "a new store starts with nothing in memory")
        let image = await store.storedImage(for: clipID)
        XCTAssertEqual(image?.cgImage?.width, 64)
        XCTAssertNotNil(store.cachedImage(for: clipID))
    }

    func testRewritingReplacesTheCachedImage() async throws {
        let store = makeStore()
        let clipID = UUID()
        try await store.write(jpeg(width: 40), for: clipID)
        _ = await store.storedImage(for: clipID)

        try await store.write(jpeg(width: 80), for: clipID)

        let image = await store.storedImage(for: clipID)
        XCTAssertEqual(image?.cgImage?.width, 80)
    }

    func testWriteRefusesDataThatIsNotAnImage() async throws {
        let store = makeStore()
        let clipID = UUID()
        do {
            try await store.write(Data("not a jpeg".utf8), for: clipID)
            XCTFail("expected the write to be refused")
        } catch {
            XCTAssertFalse(fileExists(store, clipID))
        }
    }

    func testSaveHandsTheDataBackWhenItCannotBeWritten() async throws {
        // A file where the directory should be makes every write fail.
        try Data().write(to: directory)
        let store = makeStore()
        let data = try jpeg()

        let unsaved = await store.save(data, for: UUID())
        XCTAssertEqual(unsaved, data, "the clip has to keep what the disk didn't take")

        try FileManager.default.removeItem(at: directory)
        let saved = await store.save(data, for: UUID())
        XCTAssertNil(saved)
    }

    func testCacheStaysWithinItsLimit() async throws {
        // Each 40×30 image takes at least 4,800 bytes decoded.
        let store = ThumbnailStore(directory: directory, cacheBytes: 20_000) { _ in nil }
        let ids = (0..<40).map { _ in UUID() }
        for clipID in ids {
            try await store.write(jpeg(), for: clipID)
            _ = await store.storedImage(for: clipID)
        }
        XCTAssertLessThanOrEqual(ids.filter { store.cachedImage(for: $0) != nil }.count, 4)
    }

    // MARK: - Images for clips

    func testClipNotYetMigratedShowsItsStoredData() async throws {
        let regenerator = RegeneratorSpy(result: nil)
        let clip = try insertClip(thumbnail: jpeg(width: 52))

        let image = await makeStore(regenerator: regenerator).image(for: clip)

        XCTAssertEqual(image?.cgImage?.width, 52)
        XCTAssertNotNil(clip.thumbnailData, "only the migration clears data")
        let sources = await regenerator.sources
        XCTAssertTrue(sources.isEmpty)
    }

    func testMissingFileIsRebuiltOnceAndSaved() async throws {
        let regenerator = RegeneratorSpy(result: try jpeg(width: 72))
        let store = makeStore(regenerator: regenerator)
        let clip = try insertClip(thumbnail: nil)
        clip.cloudAssetIdentifier = "CLOUD"
        clip.originalFileName = "original.mov"
        clip.trimmedFileName = "trim.mov"

        let image = await store.image(for: clip)
        XCTAssertEqual(image?.cgImage?.width, 72)
        XCTAssertTrue(fileExists(store, clip.id))

        _ = await store.image(for: clip)
        let sources = await regenerator.sources
        XCTAssertEqual(sources, [ThumbnailSource(
            clipID: clip.id,
            assetIdentifier: "Clip",
            cloudAssetIdentifier: "CLOUD",
            originalFileName: "original.mov",
            trimmedFileName: "trim.mov"
        )])
    }

    func testCorruptFileIsRebuilt() async throws {
        let good = try jpeg()
        let store = makeStore(regenerator: RegeneratorSpy(result: good))
        let clip = try insertClip(thumbnail: nil)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data("truncated".utf8).write(to: store.fileURL(for: clip.id))

        let image = await store.image(for: clip)

        XCTAssertNotNil(image)
        XCTAssertEqual(try Data(contentsOf: store.fileURL(for: clip.id)), good)
    }

    func testClipWithNoImageAnywhereGetsNone() async throws {
        let store = makeStore()
        let clip = try insertClip(thumbnail: nil)

        let image = await store.image(for: clip)

        XCTAssertNil(image)
        XCTAssertFalse(fileExists(store, clip.id))
    }

    func testDeletedClipGetsNoImage() async throws {
        let clip = try insertClip(thumbnail: jpeg())
        context.delete(clip)
        try context.save()

        let image = await makeStore().image(for: clip)

        XCTAssertNil(image)
    }

    func testRegenerationRunsAFewAtATimeAndFinishesThemAll() async throws {
        let regenerator = RegeneratorSpy(result: try jpeg(), delay: .milliseconds(10))
        let store = makeStore(regenerator: regenerator)

        let images = await withTaskGroup(of: UIImage?.self) { group in
            for index in 0..<20 {
                group.addTask {
                    await store.regeneratedImage(from: ThumbnailSource(clipID: UUID(), assetIdentifier: "\(index)"))
                }
            }
            return await group.reduce(into: []) { $0.append($1) }
        }

        XCTAssertEqual(images.compactMap { $0 }.count, 20)
        let peak = await regenerator.peak
        XCTAssertLessThanOrEqual(peak, 3)
    }

    // MARK: - Deletion

    func testDeleteRemovesTheFileAndTheCachedImage() async throws {
        let store = makeStore()
        let kept = UUID()
        let removed = UUID()
        for clipID in [kept, removed] {
            try await store.write(jpeg(), for: clipID)
            _ = await store.storedImage(for: clipID)
        }

        store.delete(for: removed)
        store.delete(for: UUID())

        XCTAssertFalse(fileExists(store, removed))
        XCTAssertNil(store.cachedImage(for: removed))
        XCTAssertTrue(fileExists(store, kept))
    }

    func testDeletingDuringRegenerationDoesNotBringTheFileBack() async throws {
        let regenerator = RegeneratorSpy(result: try jpeg(), delay: .milliseconds(100))
        let store = makeStore(regenerator: regenerator)
        let clipID = UUID()

        let pending = Task {
            await store.regeneratedImage(from: ThumbnailSource(clipID: clipID, assetIdentifier: "A"))
        }
        while await regenerator.sources.isEmpty { await Task.yield() }
        store.delete(for: clipID)
        _ = await pending.value

        XCTAssertFalse(fileExists(store, clipID))
        XCTAssertNil(store.cachedImage(for: clipID))
    }
}
