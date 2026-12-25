import CoreData
@testable import StepBack
import SwiftData
import XCTest

@MainActor
final class StepBackMigrationPlanTests: XCTestCase {

    // MARK: - Schema versions

    func testSchemaVersionIdentifiers() {
        XCTAssertEqual(SchemaV1.versionIdentifier, Schema.Version(1, 0, 0))
        XCTAssertEqual(SchemaV2.versionIdentifier, Schema.Version(2, 0, 0))
        XCTAssertEqual(SchemaV3.versionIdentifier, Schema.Version(3, 0, 0))
        XCTAssertEqual(SchemaV4.versionIdentifier, Schema.Version(4, 0, 0))
        XCTAssertEqual(SchemaV5.versionIdentifier, Schema.Version(5, 0, 0))
        XCTAssertEqual(SchemaV6.versionIdentifier, Schema.Version(6, 0, 0))
    }

    func testSchemaV6ContainsExactlyTheCurrentLiveModels() {
        // The point of this test is to fail loudly when someone adds a new
        // @Model type without versioning it. New models should land as part
        // of a SchemaV7 + migration stage, not by quietly extending V6.
        let names = Set(SchemaV6.models.map { String(describing: $0) })
        XCTAssertEqual(names, ["DanceClip", "Tag", "ClipSegment", "DrillTake", "Playlist", "PlaylistItem"])
    }

    func testFrozenSchemasKeepTheirEntityNames() {
        // The frozen copies are nested types, but their entity names must
        // still match the live classes or migration can't line them up.
        let frozen: [any VersionedSchema.Type] = [SchemaV1.self, SchemaV2.self, SchemaV3.self, SchemaV4.self]
        for schema in frozen {
            let names = Set(schema.models.map { String(describing: $0) })
            XCTAssertEqual(names, ["DanceClip", "Tag", "ClipSegment"], "\(schema)")
        }
        let v5Names = Set(SchemaV5.models.map { String(describing: $0) })
        XCTAssertEqual(v5Names, ["DanceClip", "Tag", "ClipSegment", "DrillTake"])
    }

    // MARK: - Migration plan

    func testMigrationPlanRegistersEverySchemaInOrder() {
        let names = StepBackMigrationPlan.schemas.map { String(describing: $0) }
        XCTAssertEqual(names, ["SchemaV1", "SchemaV2", "SchemaV3", "SchemaV4", "SchemaV5", "SchemaV6"])
    }

    func testMigrationPlanHasOneStagePerStep() {
        XCTAssertEqual(StepBackMigrationPlan.stages.count, 5)
    }

    // MARK: - End-to-end container construction

    func testContainerOpensWithMigrationPlan() throws {
        // Smoke test: a fresh in-memory container should construct cleanly
        // when we route through SchemaV6 + StepBackMigrationPlan, and should
        // accept inserts of every live model type.
        let schema = Schema(versionedSchema: SchemaV6.self)
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        let container = try ModelContainer(
            for: schema,
            migrationPlan: StepBackMigrationPlan.self,
            configurations: config
        )

        let context = ModelContext(container)
        let clip = DanceClip(title: "Test", assetIdentifier: "ASSET-MIG")
        let tag = Tag(name: "tag", colorHex: "#FFFFFF")
        let segment = ClipSegment(title: "Seg", startSeconds: 0, endSeconds: 1, clip: clip)
        context.insert(clip)
        context.insert(tag)
        context.insert(segment)
        try context.save()

        XCTAssertEqual(try context.fetchCount(FetchDescriptor<DanceClip>()), 1)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Tag>()), 1)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<ClipSegment>()), 1)
        XCTAssertFalse(clip.isFavorite, "a new clip is not a favourite until the user says so")
        XCTAssertFalse(clip.watchStats.hasBeenWatched, "a new clip has no watch history")
    }

    // MARK: - Stored migrations

    private func temporaryStoreURL() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("stepback-migration-\(UUID().uuidString).store")
    }

    /// Reopens `storeURL` at the current schema through the migration plan
    /// and returns the one clip it should contain.
    private func migratedClip(at storeURL: URL) throws -> DanceClip {
        let schema = Schema(versionedSchema: SchemaV6.self)
        let container = try ModelContainer(
            for: schema,
            migrationPlan: StepBackMigrationPlan.self,
            configurations: ModelConfiguration(schema: schema, url: storeURL)
        )
        let clips = try ModelContext(container).fetch(FetchDescriptor<DanceClip>())
        XCTAssertEqual(clips.count, 1)
        return try XCTUnwrap(clips.first)
    }

    func testV1StoreMigratesToCurrentPreservingDataAndRelationships() throws {
        // The V2 relationships were renamed to *Storage props (with
        // `originalName` pointing back). This is the test that proves an
        // existing V1 store carries its rows and links through that rename
        // and on through V3.
        let storeURL = temporaryStoreURL()
        defer { try? FileManager.default.removeItem(at: storeURL) }

        try autoreleasepool {
            let schemaV1 = Schema(versionedSchema: SchemaV1.self)
            let container = try ModelContainer(
                for: schemaV1,
                configurations: ModelConfiguration(schema: schemaV1, url: storeURL)
            )
            let context = ModelContext(container)
            let clip = SchemaV1.DanceClip(title: "Legacy", assetIdentifier: "ASSET-V1")
            clip.originalFileName = "legacy.mov"
            let segment = SchemaV1.ClipSegment(title: "Basic", startSeconds: 1, endSeconds: 2, clip: clip)
            let tag = SchemaV1.Tag(name: "Event", colorHex: "#FF3B7F")
            clip.tags.append(tag)
            context.insert(clip)
            context.insert(segment)
            context.insert(tag)
            try context.save()
        }

        let clip = try migratedClip(at: storeURL)
        XCTAssertEqual(clip.title, "Legacy")
        XCTAssertEqual(clip.assetIdentifier, "ASSET-V1")
        XCTAssertEqual(clip.originalFileName, "legacy.mov")
        XCTAssertNil(clip.cloudAssetIdentifier, "New V2 column starts empty")
        XCTAssertFalse(clip.isFavorite, "New V3 column starts false")
        XCTAssertEqual(clip.segments.count, 1)
        XCTAssertEqual(clip.segments.first?.title, "Basic")
        XCTAssertEqual(clip.tags.count, 1)
        XCTAssertEqual(clip.tags.first?.name, "Event")
    }

    func testV2StoreMigratesToCurrentPreservingDataAndRelationships() throws {
        // Every phone that ran the app between V2 and V3 has one of these.
        let storeURL = temporaryStoreURL()
        defer { try? FileManager.default.removeItem(at: storeURL) }

        try autoreleasepool {
            let schemaV2 = Schema(versionedSchema: SchemaV2.self)
            let container = try ModelContainer(
                for: schemaV2,
                configurations: ModelConfiguration(schema: schemaV2, url: storeURL)
            )
            let context = ModelContext(container)
            let clip = SchemaV2.DanceClip(title: "Recent", assetIdentifier: "ASSET-V2")
            clip.cloudAssetIdentifier = "CLOUD-V2"
            clip.bpm = 118
            let segment = SchemaV2.ClipSegment(title: "Whip", startSeconds: 3, endSeconds: 5, clip: clip)
            let tag = SchemaV2.Tag(name: "Blues", colorHex: "#5FE7FF")
            clip.tagsStorage = [tag]
            context.insert(clip)
            context.insert(segment)
            context.insert(tag)
            try context.save()
        }

        let clip = try migratedClip(at: storeURL)
        XCTAssertEqual(clip.title, "Recent")
        XCTAssertEqual(clip.cloudAssetIdentifier, "CLOUD-V2")
        XCTAssertEqual(clip.bpm, 118)
        XCTAssertFalse(clip.isFavorite, "New V3 column starts false")
        XCTAssertEqual(clip.watchCount, 0, "New V4 column starts at zero")
        XCTAssertEqual(clip.segments.first?.title, "Whip")
        XCTAssertEqual(clip.tags.first?.name, "Blues")
    }

    func testV3StoreMigratesToCurrentAsUnwatched() throws {
        // Every phone that ran the app with Favorites has one of these.
        let storeURL = temporaryStoreURL()
        defer { try? FileManager.default.removeItem(at: storeURL) }

        try autoreleasepool {
            let schemaV3 = Schema(versionedSchema: SchemaV3.self)
            let container = try ModelContainer(
                for: schemaV3,
                configurations: ModelConfiguration(schema: schemaV3, url: storeURL)
            )
            let context = ModelContext(container)
            let clip = SchemaV3.DanceClip(title: "Starred", assetIdentifier: "ASSET-V3")
            clip.isFavorite = true
            let segment = SchemaV3.ClipSegment(title: "Swingout", startSeconds: 2, endSeconds: 4, clip: clip)
            let tag = SchemaV3.Tag(name: "Privates", colorHex: "#FF3B7F")
            clip.tagsStorage = [tag]
            context.insert(clip)
            context.insert(segment)
            context.insert(tag)
            try context.save()
        }

        let clip = try migratedClip(at: storeURL)
        XCTAssertEqual(clip.title, "Starred")
        XCTAssertTrue(clip.isFavorite)
        XCTAssertEqual(clip.watchCount, 0)
        XCTAssertNil(clip.lastWatchedAt)
        XCTAssertEqual(clip.watchHeat, 0)
        XCTAssertNil(clip.hiddenFromRecentsAt)
        XCTAssertFalse(clip.watchStats.isListed)
        XCTAssertEqual(clip.segments.first?.title, "Swingout")
        XCTAssertEqual(clip.tags.first?.name, "Privates")
    }

}

// MARK: - V4 → V5

extension StepBackMigrationPlanTests {

    /// Writes a V4 store holding one clip with every kind of data on it.
    private func writeV4Store(at storeURL: URL) throws {
        try autoreleasepool {
            let schemaV4 = Schema(versionedSchema: SchemaV4.self)
            let container = try ModelContainer(
                for: schemaV4,
                configurations: ModelConfiguration(schema: schemaV4, url: storeURL)
            )
            let context = ModelContext(container)
            let clip = SchemaV4.DanceClip(title: "Watched", assetIdentifier: "ASSET-V4")
            clip.eventName = "Summer Jam"
            clip.notes = "Watch the anchor"
            clip.isFavorite = true
            clip.watchCount = 7
            clip.watchHeat = 2.5
            clip.lastWatchedAt = Date(timeIntervalSince1970: 1_700_000_000)
            clip.bpm = 104
            clip.beatTimesData = try JSONEncoder().encode([0.5, 1.0, 1.5])
            clip.firstDownbeatSeconds = 0.5
            clip.originalFileName = "watched.mov"
            clip.cloudAssetIdentifier = "CLOUD-V4"
            let segment = SchemaV4.ClipSegment(title: "Whip", startSeconds: 3, endSeconds: 5, clip: clip)
            segment.preferredSpeed = 0.5
            let tag = SchemaV4.Tag(name: "Blues", colorHex: "#5FE7FF")
            clip.tagsStorage = [tag]
            context.insert(clip)
            context.insert(segment)
            context.insert(tag)
            try context.save()
        }
    }

    func testFrozenV4MatchesTheStoresAlreadyOnPhones() throws {
        // Recorded from a store written by the app as shipped at V4, when
        // these models were still the live classes. A store opens only if
        // its hashes match a schema in the plan, so if this fails the
        // frozen copy is wrong and real libraries would not open.
        let shipped = [
            "ClipSegment": "fnZrA1Yp6lOzKKOI5MG2uZpA67P7cecbhAQox8+BOVE=",
            "DanceClip": "e/VICL96ZpF1Z6ogCscmHET2VdmWAlxKxGwYk/rbY84=",
            "Tag": "rRWOMTzuut8SpqxI5jlc9WUM4lFD+SkgfNMAjo3VzTw="
        ]
        let storeURL = temporaryStoreURL()
        defer { try? FileManager.default.removeItem(at: storeURL) }
        try writeV4Store(at: storeURL)

        let metadata = try NSPersistentStoreCoordinator.metadataForPersistentStore(
            ofType: NSSQLiteStoreType, at: storeURL
        )
        let hashes = try XCTUnwrap(metadata[NSStoreModelVersionHashesKey] as? [String: Data])
        XCTAssertEqual(hashes.mapValues { $0.base64EncodedString() }, shipped)
    }

    func testV4StoreMigratesToCurrentPreservingEverything() throws {
        let storeURL = temporaryStoreURL()
        defer { try? FileManager.default.removeItem(at: storeURL) }
        try writeV4Store(at: storeURL)

        let clip = try migratedClip(at: storeURL)
        XCTAssertEqual(clip.title, "Watched")
        XCTAssertEqual(clip.assetIdentifier, "ASSET-V4")
        XCTAssertEqual(clip.eventName, "Summer Jam")
        XCTAssertEqual(clip.notes, "Watch the anchor")
        XCTAssertTrue(clip.isFavorite)
        XCTAssertEqual(clip.watchCount, 7)
        XCTAssertEqual(clip.watchHeat, 2.5)
        XCTAssertEqual(clip.lastWatchedAt, Date(timeIntervalSince1970: 1_700_000_000))
        XCTAssertEqual(clip.bpm, 104)
        XCTAssertEqual(clip.beatTimes, [0.5, 1.0, 1.5])
        XCTAssertEqual(clip.firstDownbeatSeconds, 0.5)
        XCTAssertEqual(clip.originalFileName, "watched.mov")
        XCTAssertEqual(clip.cloudAssetIdentifier, "CLOUD-V4")
        XCTAssertEqual(clip.segments.count, 1)
        XCTAssertEqual(clip.segments.first?.title, "Whip")
        XCTAssertEqual(clip.segments.first?.preferredSpeed, 0.5)
        XCTAssertEqual(clip.tags.count, 1)
        XCTAssertEqual(clip.tags.first?.name, "Blues")
    }

    func testMigratedV4StoreKeepsDrillTakesAcrossReopeningAndClipDeletion() throws {
        let storeURL = temporaryStoreURL()
        defer { try? FileManager.default.removeItem(at: storeURL) }
        try writeV4Store(at: storeURL)

        let schema = Schema(versionedSchema: SchemaV6.self)
        func openStore() throws -> ModelContext {
            ModelContext(try ModelContainer(
                for: schema,
                migrationPlan: StepBackMigrationPlan.self,
                configurations: ModelConfiguration(schema: schema, url: storeURL)
            ))
        }

        try autoreleasepool {
            let context = try openStore()
            XCTAssertEqual(try context.fetchCount(FetchDescriptor<DrillTake>()), 0)
            let clip = try XCTUnwrap(try context.fetch(FetchDescriptor<DanceClip>()).first)
            let take = DrillTake(exercise: .tapTheBeat, clipTitle: clip.title)
            take.clipID = clip.id
            take.hits = 30
            context.insert(take)
            try context.save()
            context.delete(clip)
            try context.save()
        }

        let context = try openStore()
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<DanceClip>()), 0)
        let takes = try context.fetch(FetchDescriptor<DrillTake>())
        XCTAssertEqual(takes.count, 1)
        XCTAssertEqual(takes.first?.clipTitle, "Watched")
        XCTAssertEqual(takes.first?.hits, 30)
    }
}

// MARK: - V5 → V6

extension StepBackMigrationPlanTests {

    /// Writes a V5 store holding one clip with every kind of data on it,
    /// plus a finished drill.
    private func writeV5Store(at storeURL: URL) throws {
        try autoreleasepool {
            let schemaV5 = Schema(versionedSchema: SchemaV5.self)
            let container = try ModelContainer(
                for: schemaV5,
                configurations: ModelConfiguration(schema: schemaV5, url: storeURL)
            )
            let context = ModelContext(container)
            let clip = SchemaV5.DanceClip(title: "Drilled", assetIdentifier: "ASSET-V5")
            clip.eventName = "Winter Jam"
            clip.notes = "Stretch on 4"
            clip.thumbnailData = Data([1, 2, 3])
            clip.durationSeconds = 42
            clip.isFavorite = true
            clip.watchCount = 3
            clip.lastWatchedAt = Date(timeIntervalSince1970: 1_710_000_000)
            clip.bpm = 98
            clip.beatTimesData = try JSONEncoder().encode([0.25, 0.85])
            clip.firstDownbeatSeconds = 0.25
            clip.trimmedFileName = "drilled-trim.mov"
            clip.cloudAssetIdentifier = "CLOUD-V5"
            let whip = SchemaV5.ClipSegment(title: "Whip", startSeconds: 3, endSeconds: 5, clip: clip)
            whip.preferredSpeed = 0.75
            whip.notes = "Late hand"
            let tuck = SchemaV5.ClipSegment(title: "Tuck", startSeconds: 7, endSeconds: 9, clip: clip)
            tuck.orderIndex = 1
            let tag = SchemaV5.Tag(name: "Blues", colorHex: "#5FE7FF")
            clip.tagsStorage = [tag]
            let take = SchemaV5.DrillTake(clipTitle: "Drilled")
            take.exerciseRaw = ListeningExercise.tapTheBeat.rawValue
            take.clipID = clip.id
            take.hits = 28
            take.averageOffsetMs = -12.5
            context.insert(clip)
            context.insert(whip)
            context.insert(tuck)
            context.insert(tag)
            context.insert(take)
            try context.save()
        }
    }

    private func openCurrentStore(at storeURL: URL) throws -> ModelContext {
        let schema = Schema(versionedSchema: SchemaV6.self)
        return ModelContext(try ModelContainer(
            for: schema,
            migrationPlan: StepBackMigrationPlan.self,
            configurations: ModelConfiguration(schema: schema, url: storeURL)
        ))
    }

    func testFrozenV5MatchesTheStoresAlreadyOnPhones() throws {
        // Recorded from a store written by the app as shipped at V5; see
        // the V4 version of this test for why it matters.
        let shipped = [
            "ClipSegment": "fnZrA1Yp6lOzKKOI5MG2uZpA67P7cecbhAQox8+BOVE=",
            "DanceClip": "e/VICL96ZpF1Z6ogCscmHET2VdmWAlxKxGwYk/rbY84=",
            "DrillTake": "b4IF1MB77s4zG+ZpQK3rLNTyNXlSEdw3VJWM2fx+wfM=",
            "Tag": "rRWOMTzuut8SpqxI5jlc9WUM4lFD+SkgfNMAjo3VzTw="
        ]
        let storeURL = temporaryStoreURL()
        defer { try? FileManager.default.removeItem(at: storeURL) }
        try writeV5Store(at: storeURL)

        let metadata = try NSPersistentStoreCoordinator.metadataForPersistentStore(
            ofType: NSSQLiteStoreType, at: storeURL
        )
        let hashes = try XCTUnwrap(metadata[NSStoreModelVersionHashesKey] as? [String: Data])
        XCTAssertEqual(hashes.mapValues { $0.base64EncodedString() }, shipped)
    }

    func testV5StoreMigratesToCurrentPreservingEverything() throws {
        let storeURL = temporaryStoreURL()
        defer { try? FileManager.default.removeItem(at: storeURL) }
        try writeV5Store(at: storeURL)

        let context = try openCurrentStore(at: storeURL)
        let clip = try XCTUnwrap(try context.fetch(FetchDescriptor<DanceClip>()).first)
        XCTAssertEqual(clip.title, "Drilled")
        XCTAssertEqual(clip.assetIdentifier, "ASSET-V5")
        XCTAssertEqual(clip.eventName, "Winter Jam")
        XCTAssertEqual(clip.notes, "Stretch on 4")
        XCTAssertEqual(clip.thumbnailData, Data([1, 2, 3]))
        XCTAssertEqual(clip.durationSeconds, 42)
        XCTAssertTrue(clip.isFavorite)
        XCTAssertEqual(clip.watchCount, 3)
        XCTAssertEqual(clip.lastWatchedAt, Date(timeIntervalSince1970: 1_710_000_000))
        XCTAssertEqual(clip.bpm, 98)
        XCTAssertEqual(clip.beatTimes, [0.25, 0.85])
        XCTAssertEqual(clip.firstDownbeatSeconds, 0.25)
        XCTAssertEqual(clip.trimmedFileName, "drilled-trim.mov")
        XCTAssertEqual(clip.cloudAssetIdentifier, "CLOUD-V5")
        XCTAssertNil(clip.phraseConfidence, "an existing clip reads as not analysed")
        XCTAssertEqual(clip.tags.map(\.name), ["Blues"])

        let segments = clip.segments.sorted { $0.orderIndex < $1.orderIndex }
        XCTAssertEqual(segments.map(\.title), ["Whip", "Tuck"])
        XCTAssertEqual(segments.first?.preferredSpeed, 0.75)
        XCTAssertEqual(segments.first?.notes, "Late hand")

        let takes = try context.fetch(FetchDescriptor<DrillTake>())
        XCTAssertEqual(takes.count, 1)
        XCTAssertEqual(takes.first?.clipID, clip.id)
        XCTAssertEqual(takes.first?.hits, 28)
        XCTAssertEqual(takes.first?.averageOffsetMs, -12.5)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Playlist>()), 0)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<PlaylistItem>()), 0)
    }

    func testMigratedV5StoreKeepsPlaylistsAcrossReopening() throws {
        let storeURL = temporaryStoreURL()
        defer { try? FileManager.default.removeItem(at: storeURL) }
        try writeV5Store(at: storeURL)

        try autoreleasepool {
            let context = try openCurrentStore(at: storeURL)
            let clip = try XCTUnwrap(try context.fetch(FetchDescriptor<DanceClip>()).first)
            clip.phraseConfidence = 0.8
            let playlist = Playlist(title: "Warm-up")
            context.insert(playlist)
            for (index, title) in ["Tuck", "Whip", "Tuck"].enumerated() {
                let segment = try XCTUnwrap(clip.segments.first { $0.title == title })
                context.insert(PlaylistItem(orderIndex: index, playlist: playlist, segment: segment))
            }
            try context.save()
        }

        let context = try openCurrentStore(at: storeURL)
        let playlist = try XCTUnwrap(try context.fetch(FetchDescriptor<Playlist>()).first)
        let items = playlist.items.sorted { $0.orderIndex < $1.orderIndex }
        XCTAssertEqual(playlist.title, "Warm-up")
        XCTAssertEqual(items.map { $0.segment?.title }, ["Tuck", "Whip", "Tuck"])
        XCTAssertEqual(items.map { $0.clip?.title }, ["Drilled", "Drilled", "Drilled"])
        XCTAssertEqual(items.first?.clip?.phraseConfidence, 0.8)
    }

    func testEveryModelFollowsCloudKitsRules() {
        for entity in Schema(versionedSchema: SchemaV6.self).entities {
            XCTAssertTrue(entity.uniquenessConstraints.isEmpty, entity.name)
            for attribute in entity.attributes {
                XCTAssertTrue(
                    attribute.isOptional || attribute.defaultValue != nil,
                    "\(entity.name).\(attribute.name) needs a default"
                )
                XCTAssertFalse(attribute.isUnique, "\(entity.name).\(attribute.name)")
            }
            for relationship in entity.relationships {
                XCTAssertTrue(relationship.isOptional, "\(entity.name).\(relationship.name)")
                XCTAssertNotNil(relationship.inverseName, "\(entity.name).\(relationship.name)")
            }
        }
    }
}
