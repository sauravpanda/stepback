import AVFoundation
@testable import StepBack
import XCTest

final class GhostAlignmentTests: XCTestCase {

    private let range = CMTimeRange(start: ghostSeconds(10), duration: ghostSeconds(8))

    private func align(
        anchor: GhostReferenceAnchor? = nil,
        firstFrame: Double,
        duration: Double
    ) -> GhostAlignment? {
        GhostAlignment(
            anchor: anchor ?? GhostReferenceAnchor(item: ghostSeconds(10), host: ghostSeconds(500)),
            referenceRange: range,
            captureFirstFrame: ghostSeconds(firstFrame),
            captureDuration: ghostSeconds(duration)
        )
    }

    func test_cameraStartedFirst_skipsItsLeadIn() throws {
        let result = try XCTUnwrap(align(firstFrame: 499.25, duration: 20))
        XCTAssertEqual(result.captureStart.seconds, 0.75, accuracy: 0.0001)
        XCTAssertEqual(result.referenceStart.seconds, 10, accuracy: 0.0001)
        XCTAssertEqual(result.duration.seconds, 8, accuracy: 0.0001)
    }

    func test_cameraStartedLate_skipsTheReferenceInstead() throws {
        let result = try XCTUnwrap(align(firstFrame: 500.4, duration: 3))
        XCTAssertEqual(result.captureStart.seconds, 0, accuracy: 0.0001)
        XCTAssertEqual(result.referenceStart.seconds, 10.4, accuracy: 0.0001)
        XCTAssertEqual(result.duration.seconds, 3, accuracy: 0.0001)
    }

    func test_stoppedEarly_endsWithTheCamera() throws {
        let result = try XCTUnwrap(align(firstFrame: 499, duration: 4))
        XCTAssertEqual(result.duration.seconds, 3, accuracy: 0.0001)
    }

    func test_anchorTakenMidClip_givesTheSameAnswer() throws {
        let midway = GhostReferenceAnchor(item: ghostSeconds(15), host: ghostSeconds(505))
        XCTAssertEqual(
            try XCTUnwrap(align(anchor: midway, firstFrame: 499.25, duration: 20)),
            try XCTUnwrap(align(firstFrame: 499.25, duration: 20))
        )
    }

    func test_tooLittleOverlap_isRejected() {
        XCTAssertNil(align(firstFrame: 499, duration: 1.2))
        XCTAssertNil(align(firstFrame: 520, duration: 5))
    }
}

final class GhostGeometryTests: XCTestCase {

    private let sensor = CGSize(width: 1_920, height: 1_080)

    private func assertEqual(
        _ point: CGPoint, _ expected: CGPoint, file: StaticString = #filePath, line: UInt = #line
    ) {
        XCTAssertEqual(point.x, expected.x, accuracy: 0.01, file: file, line: line)
        XCTAssertEqual(point.y, expected.y, accuracy: 0.01, file: file, line: line)
    }

    func test_uprightTransform_turnsClockwiseAndStaysAtTheOrigin() {
        let expectedTopLeft: [CGFloat: CGPoint] = [
            0: .zero,
            90: CGPoint(x: 1_080, y: 0),
            180: CGPoint(x: 1_920, y: 1_080),
            270: CGPoint(x: 0, y: 1_920)
        ]
        for (degrees, corner) in expectedTopLeft {
            let transform = GhostGeometry.uprightTransform(size: sensor, clockwiseDegrees: degrees)
            assertEqual(CGPoint.zero.applying(transform), corner)
            let bounds = CGRect(origin: .zero, size: sensor).applying(transform)
            assertEqual(bounds.origin, .zero)
            XCTAssertEqual(bounds.width, Int(degrees / 90) % 2 == 1 ? 1_080 : 1_920, accuracy: 0.01)
        }
        XCTAssertEqual(
            GhostGeometry.uprightTransform(size: sensor, clockwiseDegrees: -90),
            GhostGeometry.uprightTransform(size: sensor, clockwiseDegrees: 270)
        )
    }

    func test_canvas_followsRotationAndCapsTheLongSide() {
        let uhd = CGSize(width: 3_840, height: 2_160)
        XCTAssertEqual(GhostGeometry.canvasSize(referenceSize: uhd, quarterTurns: 0), sensor)
        XCTAssertEqual(
            GhostGeometry.canvasSize(referenceSize: uhd, quarterTurns: 1),
            CGSize(width: 1_080, height: 1_920)
        )
        XCTAssertEqual(
            GhostGeometry.canvasSize(referenceSize: CGSize(width: 641, height: 359), quarterTurns: 0),
            CGSize(width: 642, height: 360)
        )
    }

    func test_placement_portraitCameraFitsInsideLandscapeReference() {
        let upright = GhostGeometry.uprightTransform(size: sensor, clockwiseDegrees: 90)
        let placed = GhostGeometry.placement(naturalSize: sensor, preferredTransform: upright, canvas: sensor)
        let frame = CGRect(origin: .zero, size: sensor).applying(placed)
        XCTAssertEqual(frame.height, 1_080, accuracy: 0.01)
        XCTAssertEqual(frame.width, 607.5, accuracy: 0.01)
        XCTAssertEqual(frame.midX, 960, accuracy: 0.01)
    }

    func test_placement_mirrorSwapsLeftAndRightOnly() {
        let canvas = CGSize(width: 1_080, height: 1_920)
        let upright = GhostGeometry.uprightTransform(size: sensor, clockwiseDegrees: 90)
        // The upright picture's top left is the raw buffer's bottom left.
        let topLeft = CGPoint(x: 0, y: 1_080)
        let plain = GhostGeometry.placement(naturalSize: sensor, preferredTransform: upright, canvas: canvas)
        let mirrored = GhostGeometry.placement(
            naturalSize: sensor, preferredTransform: upright, mirrored: true, canvas: canvas
        )
        assertEqual(topLeft.applying(plain), .zero)
        assertEqual(topLeft.applying(mirrored), CGPoint(x: 1_080, y: 0))
    }

    func test_coreImageTransform_flipsAndAbsorbsBufferPadding() {
        let canvas = CGSize(width: 960, height: 540)
        let placed = GhostGeometry.placement(naturalSize: sensor, preferredTransform: .identity, canvas: canvas)
        let transform = GhostGeometry.coreImageTransform(
            placed, source: CGSize(width: 1_920, height: 1_088), naturalSize: sensor, canvas: canvas
        )
        assertEqual(CGPoint.zero.applying(transform), .zero)
        assertEqual(CGPoint(x: 1_920, y: 1_088).applying(transform), CGPoint(x: 960, y: 540))
    }

    func test_opacity_staysWithinItsRange() {
        var settings = GhostSettings()
        XCTAssertEqual(settings.opacity, 0.5)
        XCTAssertEqual(settings.audio, .reference)
        settings.setOpacity(0.1)
        XCTAssertEqual(settings.opacity, 0.3)
        settings.setOpacity(2)
        XCTAssertEqual(settings.opacity, 0.7)
        settings.setOpacity(.nan)
        XCTAssertEqual(settings.opacity, 0.7)
    }

    func test_referenceRange_prefersLoopThenPlayhead() {
        func range(_ playhead: Double, loop: (Double, Double)? = nil) -> CMTimeRange {
            GhostReference.range(playhead: playhead, duration: 20, loopStart: loop?.0, loopEnd: loop?.1)
        }
        XCTAssertEqual(range(12, loop: (4, 9)).start.seconds, 4)
        XCTAssertEqual(range(12, loop: (4, 9)).end.seconds, 9)
        XCTAssertEqual(range(12).start.seconds, 12)
        XCTAssertEqual(range(12).end.seconds, 20)
        XCTAssertEqual(range(19).start.seconds, 0)
    }
}
