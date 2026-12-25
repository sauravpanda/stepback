@testable import StepBack
import XCTest

final class ZoomTransformTests: XCTestCase {

    private let size = CGSize(width: 400, height: 800)
    private let accuracy: CGFloat = 0.0001

    /// The content fraction displayed at `point`, via the same inverse that
    /// long-press-to-pin uses, so these tests also cover that contract.
    private func content(at point: CGPoint, in transform: ZoomTransform) -> CGPoint {
        PoseCoordinateTransform.unzoomedFraction(
            location: point,
            containerSize: size,
            scale: transform.scale,
            offset: transform.offset
        )
    }

    private func assertSameContent(
        at point: CGPoint,
        _ before: ZoomTransform,
        _ after: ZoomTransform,
        line: UInt = #line
    ) {
        let expected = content(at: point, in: before)
        let actual = content(at: point, in: after)
        XCTAssertEqual(actual.x, expected.x, accuracy: accuracy, line: line)
        XCTAssertEqual(actual.y, expected.y, accuracy: accuracy, line: line)
    }

    /// No gap may show between the content's edges and the container's.
    private func assertCoversContainer(_ transform: ZoomTransform, line: UInt = #line) {
        let topLeft = content(at: .zero, in: transform)
        let bottomRight = content(at: CGPoint(x: size.width, y: size.height), in: transform)
        XCTAssertGreaterThanOrEqual(topLeft.x, -accuracy, line: line)
        XCTAssertGreaterThanOrEqual(topLeft.y, -accuracy, line: line)
        XCTAssertLessThanOrEqual(bottomRight.x, 1 + accuracy, line: line)
        XCTAssertLessThanOrEqual(bottomRight.y, 1 + accuracy, line: line)
    }

    // MARK: - Anchor invariance

    func testZoomingInFromIdentityKeepsAnyPointStill() {
        let points = [
            CGPoint(x: 200, y: 400), CGPoint(x: 90, y: 700),
            .zero, CGPoint(x: 400, y: 800)
        ]
        for point in points {
            for scale in [1.3, 2, 5] as [CGFloat] {
                let zoomed = ZoomTransform.identity.zoomed(to: scale, around: point, in: size)
                XCTAssertEqual(zoomed.scale, scale)
                assertSameContent(at: point, .identity, zoomed)
                assertCoversContainer(zoomed)
            }
        }
    }

    func testZoomingAroundCenterLeavesOffsetZero() {
        let zoomed = ZoomTransform.identity.zoomed(to: 3, around: CGPoint(x: 200, y: 400), in: size)
        XCTAssertEqual(zoomed, ZoomTransform(scale: 3, offset: .zero))
    }

    func testZoomingFromPannedStateKeepsAnchorStill() {
        let start = ZoomTransform(scale: 2, offset: CGSize(width: 60, height: -150))
        let point = CGPoint(x: 120, y: 650)
        assertSameContent(at: point, start, start.zoomed(to: 3.5, around: point, in: size))
    }

    // MARK: - Scale limits

    func testScaleStopsAtMaximumWithAnchorStillHeld() {
        let point = CGPoint(x: 100, y: 700)
        let zoomed = ZoomTransform.identity.zoomed(to: 40, around: point, in: size)
        XCTAssertEqual(zoomed.scale, ZoomTransform.maxScale)
        assertSameContent(at: point, .identity, zoomed)
    }

    func testPinchingAtMaximumDoesNotDrift() {
        let start = ZoomTransform(scale: ZoomTransform.maxScale, offset: CGSize(width: 300, height: -900))
        let zoomed = start.zoomed(to: 12, around: CGPoint(x: 30, y: 60), in: size)
        XCTAssertEqual(zoomed.offset.width, start.offset.width, accuracy: accuracy)
        XCTAssertEqual(zoomed.offset.height, start.offset.height, accuracy: accuracy)
    }

    func testScaleStopsAtMinimum() {
        let zoomed = ZoomTransform.identity.zoomed(to: 0.2, around: CGPoint(x: 10, y: 10), in: size)
        XCTAssertEqual(zoomed.scale, ZoomTransform.minScale)
        XCTAssertEqual(zoomed.offset.width, 0, accuracy: accuracy)
        XCTAssertEqual(zoomed.offset.height, 0, accuracy: accuracy)
    }

    // MARK: - Zooming out from a panned state

    func testZoomingOutWithinBoundsKeepsAnchorStill() {
        let start = ZoomTransform(scale: 4, offset: CGSize(width: 50, height: -80))
        let point = CGPoint(x: 180, y: 420)
        assertSameContent(at: point, start, start.zoomed(to: 3, around: point, in: size))
    }

    func testZoomingOutFromACornerNeverShowsAGap() {
        // Content's bottom-right corner in view; zoom out around top-left.
        let start = ZoomTransform.identity.zoomed(to: 4, around: CGPoint(x: 400, y: 800), in: size)
        for scale in [3.5, 2.5, 1.5, 1.05] as [CGFloat] {
            let zoomed = start.zoomed(to: scale, around: .zero, in: size)
            XCTAssertEqual(zoomed.scale, scale)
            assertCoversContainer(zoomed)
        }
        let closed = start.zoomed(to: 1, around: .zero, in: size)
        XCTAssertEqual(closed.offset.width, 0, accuracy: accuracy)
        XCTAssertEqual(closed.offset.height, 0, accuracy: accuracy)
    }

    // MARK: - Pan

    func testPanMovesByTranslation() {
        let start = ZoomTransform(scale: 2, offset: CGSize(width: 10, height: 20))
        let panned = start.panned(by: CGSize(width: 30, height: -50), in: size)
        XCTAssertEqual(panned, ZoomTransform(scale: 2, offset: CGSize(width: 40, height: -30)))
    }

    func testPanStopsAtEdges() {
        let start = ZoomTransform(scale: 2, offset: .zero)
        XCTAssertEqual(
            start.panned(by: CGSize(width: 9999, height: 9999), in: size).offset,
            CGSize(width: 200, height: 400)
        )
        XCTAssertEqual(
            start.panned(by: CGSize(width: -9999, height: -9999), in: size).offset,
            CGSize(width: -200, height: -400)
        )
    }

    func testPanDoesNothingUnzoomed() {
        let panned = ZoomTransform.identity.panned(by: CGSize(width: 80, height: 80), in: size)
        XCTAssertEqual(panned, .identity)
    }

    // MARK: - Double-tap and settling

    func testDoubleTapZoomsInOnTappedPoint() {
        let point = CGPoint(x: 320, y: 720)
        let zoomed = ZoomTransform.identity.toggled(at: point, in: size)
        XCTAssertEqual(zoomed.scale, ZoomTransform.doubleTapScale)
        assertSameContent(at: point, .identity, zoomed)
    }

    func testDoubleTapWhenZoomedReturnsToIdentity() {
        let start = ZoomTransform(scale: 3, offset: CGSize(width: 40, height: 90))
        XCTAssertEqual(start.toggled(at: CGPoint(x: 5, y: 5), in: size), .identity)
    }

    func testSettledSnapsOnlyWhenEssentiallyClosed() {
        let nearlyClosed = ZoomTransform(scale: 1.005, offset: CGSize(width: 1, height: 1))
        XCTAssertFalse(nearlyClosed.isZoomed)
        XCTAssertEqual(nearlyClosed.settled, .identity)

        let open = ZoomTransform(scale: 1.2, offset: CGSize(width: 5, height: 5))
        XCTAssertTrue(open.isZoomed)
        XCTAssertEqual(open.settled, open)
    }
}
