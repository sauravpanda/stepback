import CoreGraphics

/// Orientation, mirroring and placement for the export. Everything here is
/// in video-track coordinates (origin top left, y down) unless it says so.
enum GhostGeometry {

    /// Rotates a `size` buffer clockwise by `degrees` and moves the result
    /// back to the origin — the shape of a camera file's track transform.
    /// Snaps to quarter turns: a video track can't usefully be tilted.
    static func uprightTransform(size: CGSize, clockwiseDegrees degrees: CGFloat) -> CGAffineTransform {
        guard degrees.isFinite else { return .identity }
        let turns = ((Int((degrees / 90).rounded()) % 4) + 4) % 4
        switch turns {
        case 1: return CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: size.height, ty: 0)
        case 2: return CGAffineTransform(a: -1, b: 0, c: 0, d: -1, tx: size.width, ty: size.height)
        case 3: return CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: size.width)
        default: return .identity
        }
    }

    /// The export's frame size: the reference as the user sees it, no longer
    /// than `maxDimension` on its long side and even in both directions
    /// (H.264 requires it).
    static func canvasSize(referenceSize: CGSize, quarterTurns: Int, maxDimension: CGFloat = 1_920) -> CGSize {
        let swap = quarterTurns % 2 != 0
        let width = swap ? referenceSize.height : referenceSize.width
        let height = swap ? referenceSize.width : referenceSize.height
        let scale = min(1, maxDimension / max(width, height, 1))
        func even(_ value: CGFloat) -> CGFloat { max(2, (value * scale / 2).rounded() * 2) }
        return CGSize(width: even(width), height: even(height))
    }

    /// Maps a track's raw buffer onto the canvas: orient, turn, optionally
    /// mirror left-to-right, then aspect-fit in the centre. Fit rather than
    /// fill, because filling would crop a dancer's feet.
    static func placement(
        naturalSize: CGSize,
        preferredTransform: CGAffineTransform,
        quarterTurns: Int = 0,
        mirrored: Bool = false,
        canvas: CGSize
    ) -> CGAffineTransform {
        let oriented = CGRect(origin: .zero, size: naturalSize).applying(preferredTransform)
        var transform = preferredTransform
            .concatenating(CGAffineTransform(translationX: -oriented.minX, y: -oriented.minY))
            .concatenating(uprightTransform(size: oriented.size, clockwiseDegrees: CGFloat(quarterTurns) * 90))
        let size = CGRect(origin: .zero, size: naturalSize).applying(transform).size
        guard size.width > 0, size.height > 0 else { return .identity }
        if mirrored {
            transform = transform.concatenating(CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: size.width, ty: 0))
        }
        let scale = min(canvas.width / size.width, canvas.height / size.height)
        return transform
            .concatenating(CGAffineTransform(scaleX: scale, y: scale))
            .concatenating(CGAffineTransform(
                translationX: (canvas.width - size.width * scale) / 2,
                y: (canvas.height - size.height * scale) / 2
            ))
    }

    /// Re-expresses a top-left-origin `transform` for Core Image, whose
    /// origin is bottom left. `source` is the buffer actually delivered,
    /// which can differ in size from the track's `naturalSize`.
    static func coreImageTransform(
        _ transform: CGAffineTransform,
        source: CGSize,
        naturalSize: CGSize,
        canvas: CGSize
    ) -> CGAffineTransform {
        guard source.width > 0, source.height > 0 else { return .identity }
        return CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: source.height)
            .concatenating(CGAffineTransform(
                scaleX: naturalSize.width / source.width,
                y: naturalSize.height / source.height
            ))
            .concatenating(transform)
            .concatenating(CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: canvas.height))
    }
}
