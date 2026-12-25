import CoreGraphics

/// How the zoomable player displays its content: a scale about the container's
/// *center*, followed by an offset. Pure value maths, no SwiftUI.
///
/// Zooming about any other point is expressed by choosing the offset that
/// keeps that point still, so the center-anchored representation (which
/// `PoseCoordinateTransform.unzoomedFraction` inverts) never changes.
struct ZoomTransform: Equatable {

    static let minScale: CGFloat = 1
    static let maxScale: CGFloat = 5
    static let doubleTapScale: CGFloat = 2
    /// Within this much of 1× counts as not zoomed.
    static let snapTolerance: CGFloat = 0.01

    static let identity = ZoomTransform(scale: minScale, offset: .zero)

    var scale: CGFloat
    var offset: CGSize

    var isZoomed: Bool { scale > Self.minScale + Self.snapTolerance }

    /// Zooms to `proposedScale` (limited to the allowed range), keeping
    /// whatever is displayed at `anchor` at `anchor`. The only exception is
    /// when that would pull the content's edge into view: the edge wins.
    func zoomed(to proposedScale: CGFloat, around anchor: CGPoint, in size: CGSize) -> ZoomTransform {
        let newScale = min(max(proposedScale, Self.minScale), Self.maxScale)
        let ratio = newScale / scale
        let anchorX = anchor.x - size.width / 2
        let anchorY = anchor.y - size.height / 2
        // screen = content * scale + offset, both measured from the center.
        // Hold `content` and `screen` at the anchor and solve for the offset.
        return ZoomTransform(
            scale: newScale,
            offset: CGSize(
                width: anchorX - (anchorX - offset.width) * ratio,
                height: anchorY - (anchorY - offset.height) * ratio
            )
        ).clamped(in: size)
    }

    /// Moves the content by `translation`, stopping at its edges.
    func panned(by translation: CGSize, in size: CGSize) -> ZoomTransform {
        ZoomTransform(
            scale: scale,
            offset: CGSize(
                width: offset.width + translation.width,
                height: offset.height + translation.height
            )
        ).clamped(in: size)
    }

    /// Double-tap: zoom in on `point`, or all the way out if already zoomed.
    func toggled(at point: CGPoint, in size: CGSize) -> ZoomTransform {
        isZoomed ? .identity : zoomed(to: Self.doubleTapScale, around: point, in: size)
    }

    /// Where to rest once a pinch ends: exactly 1× if it's essentially closed.
    var settled: ZoomTransform { isZoomed ? self : .identity }

    /// Keeps the content from moving off past its own edges. At scale s the
    /// content occupies s·W × s·H, so the furthest offset in each axis is half
    /// the overflow.
    private func clamped(in size: CGSize) -> ZoomTransform {
        let limitX = max(0, size.width * (scale - 1) / 2)
        let limitY = max(0, size.height * (scale - 1) / 2)
        return ZoomTransform(
            scale: scale,
            offset: CGSize(
                width: min(max(offset.width, -limitX), limitX),
                height: min(max(offset.height, -limitY), limitY)
            )
        )
    }
}
