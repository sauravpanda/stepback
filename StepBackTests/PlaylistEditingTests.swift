@testable import StepBack
import SwiftData
import XCTest

@MainActor
final class PlaylistEditingTests: XCTestCase {

    private var container: ModelContainer!
    private var playlist: Playlist!
    private var context: ModelContext { container.mainContext }

    override func setUpWithError() throws {
        let schema = Schema(versionedSchema: SchemaV6.self)
        container = try ModelContainer(
            for: schema,
            configurations: ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        )
        playlist = Playlist(title: "Routine")
        context.insert(playlist)
    }

    override func tearDown() {
        playlist = nil
        container = nil
    }

    @discardableResult
    private func addSegments(_ titles: String...) throws -> [ClipSegment] {
        let segments = titles.map { title in
            let clip = DanceClip(title: "\(title) clip", assetIdentifier: title)
            let segment = ClipSegment(title: title, startSeconds: 1, endSeconds: 3, preferredSpeed: 0.5, clip: clip)
            context.insert(clip)
            context.insert(segment)
            return segment
        }
        playlist.append(segments, in: context)
        try context.save()
        return segments
    }

    private var titles: [String] { playlist.steps.map(\.title) }
    private var indices: [Int] { playlist.orderedItems.map(\.orderIndex) }

    func testAppendingKeepsTheOrderGiven() throws {
        try addSegments("A", "B")
        try addSegments("C")
        XCTAssertEqual(titles, ["A", "B", "C"])
        XCTAssertEqual(indices, [0, 1, 2])
    }

    func testTheSamePatternCanAppearTwice() throws {
        let segments = try addSegments("A", "B")
        playlist.append([segments[0]], in: context)
        try context.save()
        XCTAssertEqual(titles, ["A", "B", "A"])
        XCTAssertEqual(Set(playlist.steps.map(\.id)).count, 3)
    }

    func testMovingMatchesListSemantics() throws {
        try addSegments("A", "B", "C", "D")
        for (source, destination) in [
            (IndexSet([0]), 3), (IndexSet([3]), 0), (IndexSet([0, 2]), 4), (IndexSet([1]), 1), (IndexSet([1, 3]), 2)
        ] {
            var expected = titles
            expected.move(fromOffsets: source, toOffset: destination)
            playlist.moveItems(from: source, to: destination)
            try context.save()
            XCTAssertEqual(titles, expected, "\(Array(source)) to \(destination)")
            XCTAssertEqual(indices, [0, 1, 2, 3])
        }
    }

    func testRemovingClosesTheGap() throws {
        try addSegments("A", "B", "C")
        playlist.removeItems(at: [1], in: context)
        XCTAssertEqual(titles, ["A", "C"], "gone before the save too")
        try context.save()
        XCTAssertEqual(titles, ["A", "C"])
        XCTAssertEqual(indices, [0, 1])
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<ClipSegment>()), 3)
    }

    func testDeletingASegmentShortensTheRoutineAndItCanStillGrow() throws {
        let segments = try addSegments("A", "B", "C")
        context.delete(segments[1])
        try context.save()
        XCTAssertEqual(titles, ["A", "C"])

        try addSegments("D")
        XCTAssertEqual(titles, ["A", "C", "D"])
        XCTAssertEqual(indices, [0, 1, 2])
    }

    func testAnItemWithoutItsSegmentIsKeptButNotPlayed() throws {
        // What a half-synced playlist looks like.
        try addSegments("A")
        context.insert(PlaylistItem(orderIndex: 1, playlist: playlist))
        try context.save()
        XCTAssertEqual(playlist.orderedItems.count, 2)
        XCTAssertEqual(titles, ["A"])
    }

    func testStepCopiesWhatThePlayerNeeds() throws {
        let segment = try XCTUnwrap(try addSegments("A").first)
        let step = try XCTUnwrap(playlist.steps.first)
        XCTAssertEqual(step.clipTitle, "A clip")
        XCTAssertEqual(step.startSeconds, 1)
        XCTAssertEqual(step.endSeconds, 3)
        XCTAssertEqual(step.speed, 0.5)

        segment.preferredSpeed = 0
        XCTAssertEqual(playlist.steps.first?.speed, 1, "a zero speed would never finish")
        segment.endSeconds = 1
        XCTAssertTrue(playlist.steps.isEmpty)
    }

    func testTitlesAndSummary() throws {
        XCTAssertEqual(Playlist.title(from: "  Friday \n"), "Friday")
        XCTAssertEqual(Playlist.title(from: "  "), "Playlist")
        XCTAssertEqual(PlaylistFormatter.summary(itemCount: 0, steps: []), "0 patterns")
        try addSegments("A")
        XCTAssertEqual(PlaylistFormatter.summary(itemCount: 1, steps: playlist.steps), "1 pattern · 4s")
        XCTAssertEqual(PlaylistFormatter.timing(4, speed: 1), "4s")
        XCTAssertEqual(PlaylistFormatter.timing(4, speed: 0.5), "4s at 0.5×")
        XCTAssertEqual(PlaylistFormatter.timing(0.4, speed: 1), "under 1s")
    }

    func testPatternGroupsSearchAcrossClipAndPattern() throws {
        try addSegments("Whip", "Tuck")
        let bare = DanceClip(title: "No patterns", assetIdentifier: "bare")
        context.insert(bare)
        let clips = try context.fetch(FetchDescriptor<DanceClip>(sortBy: [SortDescriptor(\.title)]))

        func found(_ query: String) -> [String] {
            PatternGroup.groups(from: clips, matching: LibrarySearch(query)).flatMap(\.segments).map(\.title)
        }
        XCTAssertEqual(found(""), ["Tuck", "Whip"])
        XCTAssertEqual(found("whip clip"), ["Whip"])
        XCTAssertEqual(found("nothing"), [])
    }
}
