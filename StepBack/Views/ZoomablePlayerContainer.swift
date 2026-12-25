import SwiftUI

/// Wraps video content with pinch-to-zoom, drag-to-pan (when zoomed), and
/// double-tap to toggle between 1x and 2x. Clips the content so zoomed pixels
/// don't overflow into surrounding controls.
///
/// Zooming anchors where the user points: the content between the fingers when
/// a pinch starts, or under a double-tap, stays put as the scale changes, so
/// you can zoom straight in on one dancer's feet. The display is still a
/// center-anchored scale plus an offset (see `ZoomTransform`), which is what
/// `PoseCoordinateTransform.unzoomedFraction` inverts for long-press.
///
/// Pinch and pan recognize simultaneously, but only one moves the picture at a
/// time: a pinch takes over from a pan, and a finger left down afterwards
/// resumes panning from wherever the pinch left the picture.
struct ZoomablePlayerContainer<Content: View>: View {

    private let content: Content
    private let onSingleTap: (() -> Void)?
    /// Reports a long-press as a fraction (0…1) of the *un-zoomed* container,
    /// so callers can map it back through their own letterbox/rotation to
    /// image space. Used for "hold a dancer to track them."
    private let onLongPressLocated: ((CGPoint) -> Void)?
    /// A horizontal swipe on the un-zoomed video. Zoomed, the same drag
    /// pans the picture instead, so it never fires then.
    private let onSwipe: ((PlayerSwipe.Direction) -> Void)?

    init(
        onSingleTap: (() -> Void)? = nil,
        onLongPressLocated: ((CGPoint) -> Void)? = nil,
        onSwipe: ((PlayerSwipe.Direction) -> Void)? = nil,
        @ViewBuilder content: () -> Content
    ) {
        self.onSingleTap = onSingleTap
        self.onLongPressLocated = onLongPressLocated
        self.onSwipe = onSwipe
        self.content = content()
    }

    /// Where a pan measures from. Normally the drag's own start, but after a
    /// pinch it's wherever the drag had got to, so panning resumes without
    /// jumping by the distance the finger moved while pinching.
    private struct PanOrigin {
        let transform: ZoomTransform
        let translation: CGSize
    }

    @State private var transform = ZoomTransform.identity
    /// The transform when the current pinch began; nil when not pinching.
    @State private var pinchOrigin: ZoomTransform?
    @State private var panOrigin: PanOrigin?
    /// Whether a pinch happened during the current drag, in which case the
    /// drag is part of the pinch and mustn't count as a swipe.
    @State private var dragIncludedPinch = false

    // Gesture state also resets when the system cancels a gesture, which
    // `onEnded` doesn't report. Both paths run the same (repeatable) cleanup.
    @GestureState private var isPinching = false
    @GestureState private var isDragging = false

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                // The video itself. allowsHitTesting(false) lets UIKit's
                // default touch-swallowing step out of the way so SwiftUI
                // gestures on the overlay actually fire.
                content
                    .frame(width: proxy.size.width, height: proxy.size.height)
                    .scaleEffect(transform.scale, anchor: .center)
                    .offset(transform.offset)
                    .allowsHitTesting(false)

                // Transparent gesture surface sitting on top of the video.
                Color.clear
                    .contentShape(Rectangle())
                    .gesture(
                        SimultaneousGesture(
                            magnifyGesture(in: proxy.size),
                            panGesture(in: proxy.size)
                        )
                    )
                    .onTapGesture(count: 2) { location in
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                            transform = transform.toggled(at: location, in: proxy.size)
                        }
                    }
                    // Order matters: registering the count: 1 gesture after
                    // count: 2 lets SwiftUI disambiguate — a quick second tap
                    // still triggers zoom, not two single-tap pauses.
                    .onTapGesture(count: 1) {
                        onSingleTap?()
                    }
                    // Long-press to pin a person. Sequenced before a
                    // zero-distance drag so we can read the touch location;
                    // simultaneous so it coexists with pinch/pan, and the
                    // 0.45s hold keeps it from firing on taps or quick pans.
                    .simultaneousGesture(
                        LongPressGesture(minimumDuration: 0.45)
                            .sequenced(before: DragGesture(minimumDistance: 0))
                            .onEnded { value in
                                if case .second(true, let drag?) = value {
                                    let fraction = PoseCoordinateTransform.unzoomedFraction(
                                        location: drag.location,
                                        containerSize: proxy.size,
                                        scale: transform.scale,
                                        offset: transform.offset
                                    )
                                    onLongPressLocated?(fraction)
                                }
                            }
                    )
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .clipped()
        .onChange(of: isPinching) { _, pinching in
            if !pinching { finishPinch() }
        }
        .onChange(of: isDragging) { _, dragging in
            if !dragging { finishDrag() }
        }
    }

    // MARK: - Gestures

    private func magnifyGesture(in size: CGSize) -> some Gesture {
        MagnifyGesture()
            .updating($isPinching) { _, state, _ in state = true }
            .onChanged { value in
                let origin = pinchOrigin ?? transform
                pinchOrigin = origin
                panOrigin = nil
                if isDragging { dragIncludedPinch = true }
                transform = origin.zoomed(
                    to: origin.scale * value.magnification,
                    around: value.startLocation,
                    in: size
                )
            }
            .onEnded { _ in finishPinch() }
    }

    private func finishPinch() {
        pinchOrigin = nil
        // Snap back to 1x if the user pinched essentially closed.
        withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
            transform = transform.settled
        }
    }

    private func panGesture(in size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 1)
            .updating($isDragging) { _, state, _ in state = true }
            .onChanged { value in
                guard pinchOrigin == nil else {
                    dragIncludedPinch = true
                    return
                }
                guard transform.isZoomed else { return }
                let origin = panOrigin ?? PanOrigin(
                    transform: transform,
                    translation: dragIncludedPinch ? value.translation : .zero
                )
                panOrigin = origin
                transform = origin.transform.panned(
                    by: CGSize(
                        width: value.translation.width - origin.translation.width,
                        height: value.translation.height - origin.translation.height
                    ),
                    in: size
                )
            }
            .onEnded { value in
                defer { finishDrag() }
                guard pinchOrigin == nil, !dragIncludedPinch else { return }
                if let direction = PlayerSwipe.direction(
                    for: value.translation,
                    isZoomed: transform.isZoomed
                ) {
                    onSwipe?(direction)
                }
            }
    }

    private func finishDrag() {
        panOrigin = nil
        dragIncludedPinch = false
    }
}
