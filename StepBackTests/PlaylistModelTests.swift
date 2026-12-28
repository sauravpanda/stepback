@testable import StepBack
import SwiftData
import XCTest

@MainActor
final class PlaylistModelTests: XCTestCase {

    private var container: ModelContainer!
    private var context: ModelContext { container.mainContext }

    override func setUpWithError() throws {
        let schema = Schema(versionedSchema: SchemaV6.self)
        container = try ModelContainer(
            for: schema,
            configurations: ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        )
    }

    override func tearDown() {
        container = nil
    }

    /// Two clips with one pattern each, both in one playlist.
    private func makePlaylist() throws -> (playlist: Playlist, segments: [ClipSegment]) {
        let playlist = Playlist(title: "Warm-up")
        context.insert(playlist)
        var segments: [ClipSegment] = []
        for (index, title) in ["Whip", "Tuck"].enumerated() {
            let clip = DanceClip(title: "\(title) clip", assetIdentifier: title)
            let segment = ClipSegment(title: title, startSeconds: 1, endSeconds: 2, clip: clip)
            context.insert(clip)
            context.insert(segment)
            context.insert(PlaylistItem(orderIndex: index, playlist: playlist, segment: segment))
            segments.append(segment)
        }
        try context.save()
        return (playlist, segments)
    }

    private func count<Model: PersistentModel>(_ type: Model.Type) throws -> Int {
        try context.fetchCount(FetchDescriptor<Model>())
    }

    func testItemTakesItsClipFromTheSegment() throws {
        let (playlist, segments) = try makePlaylist()
        let first = try XCTUnwrap(playlist.items.first { $0.orderIndex == 0 })
        XCTAssertEqual(first.clip, segments[0].clip)
        XCTAssertNotNil(first.clip)
    }

    func testDeletingASegmentRemovesItsItemsAndNothingElse() throws {
        let (playlist, segments) = try makePlaylist()
        context.insert(PlaylistItem(orderIndex: 2, playlist: playlist, segment: segments[0]))
        try context.save()

        context.delete(segments[0])
        try context.save()

        XCTAssertEqual(playlist.items.map { $0.segment?.title }, ["Tuck"])
        XCTAssertEqual(try count(PlaylistItem.self), 1)
        XCTAssertEqual(try count(DanceClip.self), 2)
    }

    func testDeletingAClipRemovesItsItems() throws {
        let (playlist, segments) = try makePlaylist()
        let clip = try XCTUnwrap(segments[1].clip)

        context.delete(clip)
        try context.save()

        XCTAssertEqual(playlist.items.map { $0.segment?.title }, ["Whip"])
        XCTAssertEqual(try count(PlaylistItem.self), 1)
        XCTAssertEqual(try count(ClipSegment.self), 1)
    }

    func testDeletingAPlaylistKeepsTheClipsAndSegments() throws {
        let (playlist, _) = try makePlaylist()

        context.delete(playlist)
        try context.save()

        XCTAssertEqual(try count(PlaylistItem.self), 0)
        XCTAssertEqual(try count(ClipSegment.self), 2)
        XCTAssertEqual(try count(DanceClip.self), 2)
    }
}
