import CoreMedia
@testable import StepBack
import XCTest

final class FrameTimelineTests: XCTestCase {

    private func frame(at time: Double, rate: Double) -> Int {
        Int((time * rate).rounded(.down))
    }

    func testSnapLandsInsideTheNearestFrameEvenAfterCMTimeRounding() {
        for rate in [23.976, 25, 30_000.0 / 1001, 30, 50, 59.94, 60, 120, 240] {
            let timeline = FrameTimeline(duration: 600, frameRate: rate)
            for index in stride(from: 1, to: Int(599 * rate), by: 97) {
                let snapped = timeline.snap((Double(index) + 0.3) / rate)
                let seek = CMTime(seconds: snapped, preferredTimescale: 600).seconds
                XCTAssertEqual(frame(at: seek, rate: rate), index, "rate \(rate)")
            }
        }
    }

    func testSnapIsStable() {
        for rate in [24, 59.94, 240] {
            let timeline = FrameTimeline(duration: 10, frameRate: rate)
            let once = timeline.snap(3.21)
            XCTAssertEqual(timeline.snap(once), once)
        }
    }

    func testSnapClampsToTheClip() {
        let timeline = FrameTimeline(duration: 10.01, frameRate: 30)
        XCTAssertEqual(timeline.snap(-5), 0)
        XCTAssertEqual(timeline.snap(99), 10.01)
        XCTAssertEqual(timeline.snap(.nan), 0)
    }

    func testUnknownFrameRateFallsBack() {
        XCTAssertEqual(FrameTimeline(duration: 1, frameRate: 0).frameRate, 30)
        XCTAssertEqual(FrameTimeline.usableFrameRate(nil), 30)
        XCTAssertEqual(FrameTimeline.usableFrameRate(59.94), 59.94)
        XCTAssertEqual(FrameTimeline(duration: .nan, frameRate: 30).duration, 0)
    }
}

final class RulerScaleTests: XCTestCase {

    private let timeline = FrameTimeline(duration: 60, frameRate: 30)
    private let scale = RulerScale(width: 360, center: 10)

    func testWindowSpansTwoSecondsEachSide() {
        XCTAssertEqual(scale.xPosition(of: 8), 0)
        XCTAssertEqual(scale.xPosition(of: 10), 180)
        XCTAssertEqual(scale.xPosition(of: 12), 360)
        XCTAssertEqual(scale.visibleRange(in: timeline), 8...12)
        XCTAssertEqual(RulerScale(width: 360, center: 1).visibleRange(in: timeline), 0...3)
    }

    func testEveryFrameIsTickedAtThirtyFramesPerSecond() {
        let ticks = scale.frameTicks(in: timeline)
        XCTAssertEqual(ticks.count, 121)
        XCTAssertEqual(ticks.first ?? 0, 8, accuracy: 1e-9)
        XCTAssertEqual(ticks.last ?? 0, 12, accuracy: 1e-9)
    }

    func testHighFrameRatesThinOutTicks() {
        XCTAssertEqual(scale.framesPerTick(frameRate: 60), 2)
        XCTAssertEqual(scale.framesPerTick(frameRate: 240), 10)
    }

    func testTicksStopAtTheClipBounds() {
        let ticks = RulerScale(width: 360, center: 0).frameTicks(in: timeline)
        XCTAssertEqual(ticks.first, 0)
        XCTAssertEqual(ticks.count, 61)
        XCTAssertTrue(scale.frameTicks(in: FrameTimeline(duration: 0, frameRate: 30)).isEmpty)
    }

    func testDraggingLeftMovesForward() {
        var drag = RulerDrag(startingAt: 10, translation: -2)
        let target = drag.update(translation: -92, scale: scale, timeline: timeline)
        XCTAssertEqual(target, timeline.snap(11))
    }

    func testSmallMovesAccumulateIntoFrames() {
        var drag = RulerDrag(startingAt: 10, translation: 0)
        var target = 10.0
        for point in 1...90 {
            target = drag.update(translation: CGFloat(-point), scale: scale, timeline: timeline)
        }
        XCTAssertEqual(target, timeline.snap(11))
    }

    func testReversingAfterOvershootRespondsImmediately() {
        var drag = RulerDrag(startingAt: 0.5, translation: 0)
        XCTAssertEqual(drag.update(translation: 1000, scale: scale, timeline: timeline), 0)
        XCTAssertEqual(drag.update(translation: 910, scale: scale, timeline: timeline), timeline.snap(1))
    }
}

final class SeekCoalescerTests: XCTestCase {

    func testOnlyTheNewestTargetWaits() throws {
        var seeks = SeekCoalescer()
        let first = try XCTUnwrap(seeks.request(1))
        XCTAssertNil(seeks.request(2))
        XCTAssertNil(seeks.request(3))
        let next = try XCTUnwrap(seeks.finished(first))
        XCTAssertEqual(next.time, 3)
        XCTAssertNil(seeks.finished(next))
        XCTAssertFalse(seeks.isBusy)
    }

    func testRepeatOfTheFinishedTargetIsDropped() throws {
        var seeks = SeekCoalescer()
        let first = try XCTUnwrap(seeks.request(1))
        XCTAssertNil(seeks.request(1))
        XCTAssertNil(seeks.finished(first))
        XCTAssertFalse(seeks.isBusy)
    }

    func testCancelledSeekCannotDisturbALaterOne() throws {
        var seeks = SeekCoalescer()
        let old = try XCTUnwrap(seeks.request(1))
        XCTAssertNil(seeks.request(2))
        seeks.cancel()
        let new = try XCTUnwrap(seeks.request(1))
        XCTAssertNil(seeks.finished(old))
        XCTAssertTrue(seeks.isBusy)
        XCTAssertNil(seeks.finished(new))
        XCTAssertFalse(seeks.isBusy)
    }
}
