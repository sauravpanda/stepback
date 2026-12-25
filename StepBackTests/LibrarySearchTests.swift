@testable import StepBack
import SwiftData
import XCTest

/// Matching clips against the Library's search field.
@MainActor
final class LibrarySearchTests: XCTestCase {

    private var container: ModelContainer!
    private var context: ModelContext { container.mainContext }

    override func setUp() async throws {
        container = try ModelContainer(
            for: DanceClip.self, Tag.self, ClipSegment.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
    }

    override func tearDown() async throws {
        container = nil
    }

    private func clip(_ title: String, notes: String = "", in albums: [Tag] = []) -> DanceClip {
        let clip = DanceClip(title: title, assetIdentifier: title, notes: notes)
        context.insert(clip)
        clip.tags = albums
        return clip
    }

    private func album(_ name: String) -> Tag {
        let tag = Tag(name: name, colorHex: "#5FE7FF")
        context.insert(tag)
        return tag
    }

    func testBlankQueryIsInactiveAndMatchesEverything() {
        for query in ["", "   ", " \n\t"] {
            let search = LibrarySearch(query)
            XCTAssertFalse(search.isActive)
            XCTAssertTrue(search.matches(clip("anything")))
        }
    }

    func testMatchesTitleNotesAndAlbumNames() {
        let whip = clip("Basket whip", notes: "Keep the frame", in: [album("Blues"), album("Workshop")])
        XCTAssertTrue(LibrarySearch("basket").matches(whip))
        XCTAssertTrue(LibrarySearch("frame").matches(whip))
        XCTAssertTrue(LibrarySearch("blues").matches(whip))
        XCTAssertTrue(LibrarySearch("workshop").matches(whip))
        XCTAssertFalse(LibrarySearch("sugar").matches(whip))
    }

    func testMatchesPartOfAWord() {
        XCTAssertTrue(LibrarySearch("shop").matches(clip("Workshop recap")))
    }

    func testIgnoresCaseAndAccentsBothWays() {
        XCTAssertTrue(LibrarySearch("RENE").matches(clip("René and partner")))
        XCTAssertTrue(LibrarySearch("rené").matches(clip("Rene and partner")))
    }

    func testCurlyAndStraightApostrophesMatch() {
        XCTAssertTrue(LibrarySearch("don\u{2019}t").matches(clip("Don't rush")))
        XCTAssertTrue(LibrarySearch("don't").matches(clip("Don\u{2019}t rush")))
    }

    func testEveryWordMustMatchButInAnyFieldAndOrder() {
        let whip = clip("Basket whip", notes: "Keep the frame", in: [album("Blues")])
        XCTAssertTrue(LibrarySearch("whip basket").matches(whip))
        XCTAssertTrue(LibrarySearch("blues  frame whip ").matches(whip))
        XCTAssertFalse(LibrarySearch("whip sugar").matches(whip))
    }

    func testAWordCannotSpanTwoFields() {
        XCTAssertFalse(LibrarySearch("whipkeep").matches(clip("whip", notes: "keep")))
    }

    func testCombinesWithACollectionAndBoundsTheNeighbors() {
        let blues = album("Blues")
        let first = clip("whip one", in: [blues])
        let other = clip("sugar push", in: [blues])
        let second = clip("whip two", in: [blues])
        let elsewhere = clip("whip three")
        let collection = LibraryCollection.album(blues.id)
        let search = LibrarySearch("whip")

        let shown = [first, other, second, elsewhere].filter { collection.contains($0) && search.matches($0) }

        XCTAssertEqual(shown, [first, second])
        XCTAssertEqual(ClipNeighbors(of: first, in: shown), ClipNeighbors(previous: nil, next: second))
        XCTAssertEqual(ClipNeighbors(of: second, in: shown), ClipNeighbors(previous: first, next: nil))
    }

    func testScrollIdentityIgnoresSpacingButNotWords() {
        func identity(_ query: String) -> LibraryScrollIdentity {
            LibraryScrollIdentity(collection: .all, terms: LibrarySearch(query).terms)
        }
        XCTAssertEqual(identity("whip"), identity(" whip "))
        XCTAssertNotEqual(identity("whip"), identity("whips"))
    }

    func testOnlyAllHasNoSearchScopeHint() {
        XCTAssertNil(LibraryCollection.all.searchScopeHint)
        XCTAssertNotNil(LibraryCollection.favorites.searchScopeHint)
        XCTAssertNotNil(LibraryCollection.album(UUID()).searchScopeHint)
        XCTAssertNotNil(LibraryCollection.unfiled.searchScopeHint)
    }
}
