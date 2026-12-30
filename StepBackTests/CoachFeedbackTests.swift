@testable import StepBack
import XCTest

final class CoachFeedbackTests: XCTestCase {

    private func moment(_ id: String, _ start: Double, _ end: Double? = nil) -> CoachMoment {
        CoachMoment(id: id, start: start, end: end, kind: .refine, closeLook: false, text: "", fix: nil, counts: nil)
    }

    private func report(
        _ id: String,
        recordedAt: [Double],
        duration: Double = 100,
        moments: [CoachMoment] = []
    ) -> CoachReport {
        CoachReport(
            id: id, title: id, result: nil, recordedAt: recordedAt, duration: duration, caution: nil,
            summary: "", workOn: "", doingWell: [], themes: [], moments: moments
        )
    }

    private func match(_ time: Double, _ duration: Double?, _ reports: [CoachReport]) -> String? {
        CoachFeedbackMatcher.report(
            recordedAt: Date(timeIntervalSince1970: time), duration: duration, in: reports
        )?.id
    }

    // MARK: - Matching

    func testMatchesByRecordingTimeDespiteSubSecondDrift() {
        let reports = [report("song1", recordedAt: [1000]), report("song2", recordedAt: [1180])]
        XCTAssertEqual(match(999.4, 100.03, reports), "song1")
        XCTAssertEqual(match(1180, 100, reports), "song2")
    }

    func testEqualDurationAloneIsNotAMatch() {
        XCTAssertNil(match(500_000, 100, [report("song1", recordedAt: [1000])]))
    }

    func testSameTimeButDifferentLengthIsNotAMatch() {
        XCTAssertNil(match(1000, 60, [report("song1", recordedAt: [1000])]))
    }

    func testTrimmedClipMatchesOnTimeAlone() {
        XCTAssertEqual(match(1000, nil, [report("song1", recordedAt: [1000])]), "song1")
    }

    func testFallsBackToSecondRecordingTime() {
        XCTAssertEqual(match(9000, 100, [report("song1", recordedAt: [1000, 9000])]), "song1")
    }

    func testClosestRecordingWins() {
        let reports = [report("far", recordedAt: [1001.5]), report("near", recordedAt: [1000.1])]
        XCTAssertEqual(match(1000, 100, reports), "near")
    }

    // MARK: - Trimmed timelines

    func testTrimShiftsMomentsAndDropsTheCutOnes() {
        let source = report("song", recordedAt: [0], moments: [
            moment("cut", 5, 8), moment("straddles", 9, 12), moment("inside", 20, 22),
            moment("point", 30), moment("after", 70, 72)
        ])
        let moved = CoachFeedbackMatcher.moments(of: source, on: .trimmed(start: 10, end: 60))
        XCTAssertEqual(moved.map(\.id), ["straddles", "inside", "point"])
        XCTAssertEqual(moved.map(\.start), [0, 10, 20])
        XCTAssertEqual(moved.map(\.end), [2, 12, nil])
    }

    func testUnknownTrimShowsNoMoments() {
        let source = report("song", recordedAt: [0], moments: [moment("a", 5)])
        XCTAssertTrue(CoachFeedbackMatcher.moments(of: source, on: .unknown).isEmpty)
        XCTAssertTrue(CoachFeedbackMatcher.shift([5], onto: .unknown).isEmpty)
    }

    func testClipTimelineReadsTheTrimFileName() {
        let clip = DanceClip(title: "", assetIdentifier: "")
        XCTAssertEqual(clip.coachTimeline, .original)
        clip.trimmedFileName = TrimStorage.makeFileName(start: 3, end: 40)
        XCTAssertEqual(clip.coachTimeline, .trimmed(start: 3, end: 40))
        clip.trimmedFileName = "legacy.mov"
        XCTAssertEqual(clip.coachTimeline, .unknown)
    }

    // MARK: - Loop range

    func testLoopGivesShortMomentsARunUpAndRunOut() {
        XCTAssertEqual(moment("a", 10, 10.5).loopRange(clipDuration: 100), 8...12)
        XCTAssertEqual(moment("a", 10, 20).loopRange(clipDuration: 100), 8...20)
        XCTAssertEqual(moment("a", 10).loopRange(clipDuration: 100), 8...14)
    }

    func testLoopStaysInsideTheClip() {
        XCTAssertEqual(moment("a", 1).loopRange(clipDuration: 100), 0...5)
        XCTAssertEqual(moment("a", 99).loopRange(clipDuration: 100), 97...100)
        XCTAssertEqual(moment("a", 50).loopRange(clipDuration: 10), 10...10)
    }

    // MARK: - File

    private let json = """
    {"version":1,"generated":"2026-12-11","reports":[{"id":"a","title":"Event · Final · Song 1",
    "event":"Event","date":"2026-12-01","result":null,"recorded_at":[1000.0],"duration":100.5,"caution":null,
    "summary":"s","work_on":"w","doing_well":["d"],"themes":[{"title":"t","detail":"d","examples":[1.5]}],
    "moments":[{"id":"note-0","start":1,"end":2.5,"kind":"keep","close_look":false,"text":"x","fix":null,"counts":"1"},
    {"id":"zoom-0","start":3,"end":null,"kind":"brand-new","close_look":true,"text":"y","fix":"z","counts":null}]}]}
    """

    func testDecodesTheExportersShape() throws {
        let file = try CoachFeedbackFile.decode(Data(json.utf8))
        let decoded = try XCTUnwrap(file.reports.first)
        XCTAssertEqual(decoded.recordedAt, [1000])
        XCTAssertEqual(decoded.workOn, "w")
        XCTAssertEqual(decoded.moments.map(\.kind), [.keep, .question])
        XCTAssertTrue(decoded.moments[1].closeLook)
    }

    func testRejectsANewerFormat() {
        let newer = json.replacingOccurrences(of: "\"version\":1", with: "\"version\":2")
        XCTAssertThrowsError(try CoachFeedbackFile.decode(Data(newer.utf8)))
    }

    @MainActor
    func testImportPersistsAndABadFileLeavesItAlone() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let good = folder.appendingPathComponent("good.json")
        let bad = folder.appendingPathComponent("bad.json")
        try Data(json.utf8).write(to: good)
        try Data("{}".utf8).write(to: bad)
        let saved = folder.appendingPathComponent("saved/feedback.json")

        let store = CoachFeedbackStore(fileURL: saved)
        try await store.importFile(at: good)
        do {
            try await store.importFile(at: bad)
            XCTFail("A file that doesn't parse should throw")
        } catch {}

        let reopened = CoachFeedbackStore(fileURL: saved)
        await reopened.loadIfNeeded()
        XCTAssertEqual(reopened.reports.map(\.id), ["a"])

        let clip = DanceClip(
            title: "", assetIdentifier: "", dateAdded: Date(timeIntervalSince1970: 1000), durationSeconds: 100.5
        )
        XCTAssertEqual(reopened.report(for: clip)?.id, "a")
    }

    func testSyncOutcomeMessage() {
        XCTAssertEqual(CoachVideoSync.Outcome(added: 1).message, "Added 1 video.")
        XCTAssertEqual(
            CoachVideoSync.Outcome(added: 4, failed: 1, missing: ["a", "b"]).message,
            "Added 4 videos. 1 couldn't be loaded; try again on Wi-Fi. 2 not on this phone."
        )
    }

    // MARK: - Song map

    private func phrase(_ time: Double, _ acknowledged: Bool?) -> CoachSong.Phrase {
        CoachSong.Phrase(
            time: time, kind: "section", acknowledged: acknowledged,
            response: acknowledged == true ? "stop" : "none", timing: acknowledged == true ? "on" : "none", how: ""
        )
    }

    func testSongMovesOntoATrimmedClip() {
        let song = CoachSong(
            bpm: 100, feel: nil, beats: [5, 15, 25], energy: [0.1, 0.5, 0.9], eights: [5, 15],
            phrases: [phrase(5, true), phrase(15, false)]
        ).shifted(onto: .trimmed(start: 10, end: 20))
        XCTAssertEqual(song.beats, [5])
        XCTAssertEqual(song.energy, [0.5])
        XCTAssertEqual(song.eights, [5])
        XCTAssertEqual(song.phrases.map(\.time), [5])
        XCTAssertEqual(song.phrases.map(\.acknowledged), [false])
    }

    func testSongWithoutLoudnessKeepsItsPhrases() {
        let song = CoachSong(bpm: 100, feel: nil, beats: [], energy: [], eights: [5], phrases: [phrase(5, nil)])
            .shifted(onto: .original)
        XCTAssertEqual(song.phrases.count, 1)
        XCTAssertEqual(song.eights, [5])
    }

    func testPhraseScoreLeavesOutWhatCouldNotBeSeen() {
        let song = CoachSong(
            bpm: 100, feel: nil, beats: [], energy: [], eights: [],
            phrases: [phrase(1, true), phrase(2, false), phrase(3, nil)]
        )
        XCTAssertEqual(song.phraseScore.marked, 1)
        XCTAssertEqual(song.phraseScore.seen, 2)
        XCTAssertEqual(song.phrases.map(\.verdict), ["Marked · stop · on time", "Not marked", "Couldn't see"])
    }

    func testCountsDownToTheNextPhraseChange() {
        // 120 BPM: a count is half a second.
        let song = CoachSong(
            bpm: 120, feel: nil, beats: [], energy: [], eights: [], phrases: [phrase(10, true), phrase(26, false)]
        )
        XCTAssertNil(song.phrase(at: 9))
        XCTAssertEqual(song.countsToNextPhrase(at: 9), 2)
        XCTAssertEqual(song.countsToNextPhrase(at: 9.9), 1)
        XCTAssertEqual(song.countsToNextPhrase(at: 10), 32)
        XCTAssertEqual(song.phrase(at: 10)?.time, 10)
        XCTAssertTrue(song.isPhraseChange(at: 10.9))
        XCTAssertFalse(song.isPhraseChange(at: 11.1))
        XCTAssertNil(song.countsToNextPhrase(at: 30))
    }

    // MARK: - Videos copied from a computer

    func testOnlyClipsWithoutAPhotosOriginalExistOnlyInApp() {
        let photos = DanceClip(title: "", assetIdentifier: "abc")
        photos.originalFileName = "copy.mov"
        XCTAssertFalse(photos.existsOnlyInApp)
        let copied = DanceClip(title: "", assetIdentifier: "")
        copied.originalFileName = "only.mov"
        XCTAssertTrue(copied.existsOnlyInApp)
    }

    // MARK: - Coach tab

    func testReportsGroupByEventNewestFirstInDancedOrder() {
        let events = CoachEvent.events(in: [
            report("Semi song 1 · Spring Fling", recordedAt: [100]),
            report("Final song 2 · Autumn Ball", recordedAt: [520]),
            report("Final song 1 · Autumn Ball", recordedAt: [500])
        ])
        XCTAssertEqual(events.map(\.name), ["Autumn Ball", "Spring Fling"])
        XCTAssertEqual(events[0].reports.map(\.titleParts.song), ["Final song 1", "Final song 2"])
    }

    func testTitleWithoutAnEventStandsAlone() {
        let parts = report("Practice", recordedAt: [1]).titleParts
        XCTAssertEqual(parts.song, "Practice")
        XCTAssertEqual(parts.event, "Practice")
    }
}
