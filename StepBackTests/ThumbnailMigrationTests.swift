@testable import StepBack
import SwiftData
import XCTest

@MainActor
final class ThumbnailMigrationTests: ThumbnailTestCase {

    func testMigrationMovesDataToFilesAndClearsIt() async throws {
        let store = makeStore()
        var expected: [UUID: Data] = [:]
        for index in 0..<7 {
            let data = try jpeg(width: CGFloat(20 + index))
            expected[try insertClip("clip \(index)", thumbnail: data).id] = data
        }
        let bare = try insertClip("no thumbnail", thumbnail: nil)

        let moved = await ThumbnailMigration.run(in: context, store: store, batchSize: 3)

        XCTAssertEqual(moved, 7)
        for (clipID, data) in expected {
            XCTAssertEqual(try Data(contentsOf: store.fileURL(for: clipID)), data)
        }
        XCTAssertFalse(fileExists(store, bare.id))
        // A second context sees only what was saved.
        let saved = try ModelContext(container).fetch(FetchDescriptor<DanceClip>())
        XCTAssertEqual(saved.count, 8)
        XCTAssertTrue(saved.allSatisfy { $0.thumbnailData == nil })
        let again = await ThumbnailMigration.run(in: context, store: store)
        XCTAssertEqual(again, 0)
    }

    func testMigrationSurvivesReopeningTheStoreFromDisk() async throws {
        let storeURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("stepback-thumbnail-store-\(UUID().uuidString).store")
        defer {
            for suffix in ["", "-shm", "-wal"] {
                try? FileManager.default.removeItem(atPath: storeURL.path + suffix)
            }
        }
        let data = try jpeg()
        container = try makeContainer(at: storeURL)
        let clipID = try insertClip(thumbnail: data).id
        container = try makeContainer(at: storeURL)

        let store = makeStore()
        await ThumbnailMigration.run(in: context, store: store)
        container = try makeContainer(at: storeURL)

        let clip = try XCTUnwrap(context.fetch(FetchDescriptor<DanceClip>()).first)
        XCTAssertEqual(clip.id, clipID)
        XCTAssertNil(clip.thumbnailData)
        XCTAssertEqual(try Data(contentsOf: store.fileURL(for: clip.id)), data)
    }

    func testMigrationKeepsTheDataWhenTheFileCannotBeWritten() async throws {
        try Data().write(to: directory)
        let data = try jpeg()
        let clip = try insertClip(thumbnail: data)

        let moved = await ThumbnailMigration.run(in: context, store: makeStore())

        XCTAssertEqual(moved, 0)
        XCTAssertEqual(clip.thumbnailData, data)
    }

    func testMigrationKeepsDataThatDoesNotDecodeAndCarriesOn() async throws {
        let store = makeStore()
        let broken = try insertClip("broken", thumbnail: Data("garbage".utf8))
        let good = try insertClip("good", thumbnail: jpeg())

        let moved = await ThumbnailMigration.run(in: context, store: store)

        XCTAssertEqual(moved, 1)
        XCTAssertNotNil(broken.thumbnailData)
        XCTAssertNil(good.thumbnailData)
    }

    func testMigrationInterruptedPartWayLosesNothingAndResumes() async throws {
        let store = makeStore()
        for index in 0..<30 {
            try insertClip("clip \(index)", thumbnail: jpeg(width: CGFloat(20 + index)))
        }

        let context = context
        let task = Task { @MainActor in
            await ThumbnailMigration.run(in: context, store: store, batchSize: 1)
        }
        while try context.fetch(FetchDescriptor<DanceClip>()).allSatisfy({ $0.thumbnailData != nil }) {
            await Task.yield()
        }
        task.cancel()
        let first = await task.value

        XCTAssertGreaterThan(first, 0)
        XCTAssertLessThan(first, 30, "cancelled too late to test an interruption")
        for clip in try ModelContext(container).fetch(FetchDescriptor<DanceClip>()) {
            XCTAssertTrue(clip.thumbnailData != nil || fileExists(store, clip.id), "\(clip.title) lost its image")
        }

        let second = await ThumbnailMigration.run(in: context, store: store)
        XCTAssertEqual(first + second, 30)
    }

    func testMigrationInterruptedBetweenWriteAndClearIsRepeatedSafely() async throws {
        let store = makeStore()
        let data = try jpeg()
        let clip = try insertClip(thumbnail: data)
        // The app died after the file was confirmed but before the save.
        try await store.write(data, for: clip.id)

        let moved = await ThumbnailMigration.run(in: context, store: store)

        XCTAssertEqual(moved, 1)
        XCTAssertNil(clip.thumbnailData)
        XCTAssertEqual(try Data(contentsOf: store.fileURL(for: clip.id)), data)
    }

    func testDeletingAClipDuringMigrationLeavesNoFile() async throws {
        let store = makeStore()
        let clip = try insertClip(thumbnail: jpeg())
        let clipID = clip.id
        let context = context

        let migration = Task { @MainActor in
            await ThumbnailMigration.run(in: context, store: store)
        }
        await Task.yield()
        store.delete(for: clipID)
        context.delete(clip)
        try context.save()
        _ = await migration.value

        XCTAssertFalse(fileExists(store, clipID))
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<DanceClip>()), 0)
    }
}
