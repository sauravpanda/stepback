import CoreMedia

/// One observation tying the reference clip's timeline to the host clock:
/// "at host time `host`, the clip was showing `item`". Playback runs at 1×,
/// so a single observation fixes the whole mapping.
struct GhostReferenceAnchor: Equatable {
    let item: CMTime
    let host: CMTime
}

/// Which part of the reference and which part of the camera file belong
/// together in the export.
///
/// Both recordings are placed on the host clock — the camera through its
/// first frame's timestamp, the reference through `GhostReferenceAnchor` —
/// and only the stretch where both were running is kept.
struct GhostAlignment: Equatable {

    /// Anything shorter isn't worth opening a review screen for.
    static let minimumDuration = CMTime(value: 1, timescale: 2)
    private static let timescale: CMTimeScale = 60_000

    /// Offset into the reference asset where the export starts.
    let referenceStart: CMTime
    /// Offset into the camera file showing the same instant.
    let captureStart: CMTime
    let duration: CMTime

    /// Nil when the two recordings overlap for less than `minimumDuration`.
    init?(
        anchor: GhostReferenceAnchor,
        referenceRange: CMTimeRange,
        captureFirstFrame: CMTime,
        captureDuration: CMTime
    ) {
        let referenceStartHost = anchor.host + (referenceRange.start - anchor.item)
        let referenceEndHost = referenceStartHost + referenceRange.duration
        let start = CMTimeMaximum(referenceStartHost, captureFirstFrame)
        let end = CMTimeMinimum(referenceEndHost, captureFirstFrame + captureDuration)
        guard end - start >= Self.minimumDuration else { return nil }

        func rounded(_ time: CMTime) -> CMTime {
            CMTimeConvertScale(time, timescale: Self.timescale, method: .roundHalfAwayFromZero)
        }
        referenceStart = rounded(referenceRange.start + (start - referenceStartHost))
        captureStart = rounded(start - captureFirstFrame)
        duration = rounded(end - start)
    }
}
