import AVFoundation
import os

/// The user's choices on the review screen.
struct GhostSettings: Equatable {

    enum Audio: Equatable {
        /// The reference clip's own sound — the default. The camera file has
        /// no audio track: re-recording the music through the microphone
        /// would only add an echo of it.
        case reference
        case silent
    }

    static let opacityRange: ClosedRange<Double> = 0.3...0.7

    private(set) var opacity: Double = 0.5
    /// Matches the front-camera preview, where your left is screen left.
    var mirrored = true
    var audio: Audio = .reference

    mutating func setOpacity(_ value: Double) {
        guard value.isFinite else { return }
        opacity = min(max(value, Self.opacityRange.lowerBound), Self.opacityRange.upperBound)
    }
}

/// The reference and the camera file laid over each other in one timeline.
struct GhostComposite {

    let composition: AVComposition
    let canvas: CGSize
    let frameDuration: CMTime
    private let reference: Source
    private let ghost: Source
    private let quarterTurns: Int

    private struct Source {
        let trackID: CMPersistentTrackID
        let naturalSize: CGSize
        let preferredTransform: CGAffineTransform
    }

    static func build(
        reference: AVAsset,
        quarterTurns: Int,
        capture: AVAsset,
        alignment: GhostAlignment,
        audio: GhostSettings.Audio
    ) async throws -> GhostComposite {
        guard let referenceTrack = try await reference.loadTracks(withMediaType: .video).first else {
            throw GhostFailure.referenceUnplayable
        }
        guard let captureTrack = try await capture.loadTracks(withMediaType: .video).first else {
            throw GhostFailure.captureFailed("The recording has no picture.")
        }
        let composition = AVMutableComposition()
        let referenceSource = try await insert(
            referenceTrack, from: alignment.referenceStart, duration: alignment.duration, into: composition
        )
        let ghostSource = try await insert(
            captureTrack, from: alignment.captureStart, duration: alignment.duration, into: composition
        )
        if audio == .reference, let audioTrack = try await reference.loadTracks(withMediaType: .audio).first {
            _ = try await insert(
                audioTrack, from: alignment.referenceStart, duration: alignment.duration, into: composition
            )
        }

        let oriented = VideoFrame.orientedSize(
            naturalSize: referenceSource.naturalSize,
            preferredTransform: referenceSource.preferredTransform
        )
        let frameRate = try await referenceTrack.load(.nominalFrameRate)
        return GhostComposite(
            composition: composition,
            canvas: GhostGeometry.canvasSize(referenceSize: oriented, quarterTurns: quarterTurns),
            frameDuration: Self.frameDuration(nominalFrameRate: frameRate),
            reference: referenceSource,
            ghost: ghostSource,
            quarterTurns: quarterTurns
        )
    }

    /// The reference's own rate within reason: slow-motion clips would
    /// otherwise export at 240 fps for a 30 fps ghost.
    static func frameDuration(nominalFrameRate: Float) -> CMTime {
        guard nominalFrameRate.isFinite, nominalFrameRate > 0 else { return CMTime(value: 1, timescale: 30) }
        let rate = min(max(nominalFrameRate, 24), 60)
        return CMTime(value: 1_000, timescale: CMTimeScale((rate * 1_000).rounded()))
    }

    func videoComposition(settings: GhostSettings) -> AVVideoComposition {
        let video = AVMutableVideoComposition()
        video.customVideoCompositorClass = GhostCompositor.self
        video.renderSize = canvas
        video.frameDuration = frameDuration
        // Pins the blend to SDR, so an HDR reference is tone-mapped on the
        // way in instead of being mixed with SDR camera frames as-is.
        video.colorPrimaries = AVVideoColorPrimaries_ITU_R_709_2
        video.colorTransferFunction = AVVideoTransferFunction_ITU_R_709_2
        video.colorYCbCrMatrix = AVVideoYCbCrMatrix_ITU_R_709_2
        video.instructions = [
            GhostInstruction(
                timeRange: CMTimeRange(start: .zero, duration: composition.duration),
                reference: layer(for: reference, quarterTurns: quarterTurns, mirrored: false),
                ghost: layer(for: ghost, quarterTurns: 0, mirrored: settings.mirrored),
                opacity: settings.opacity
            )
        ]
        return video
    }

    private func layer(for source: Source, quarterTurns: Int, mirrored: Bool) -> GhostInstruction.Layer {
        GhostInstruction.Layer(
            trackID: source.trackID,
            naturalSize: source.naturalSize,
            placement: GhostGeometry.placement(
                naturalSize: source.naturalSize,
                preferredTransform: source.preferredTransform,
                quarterTurns: quarterTurns,
                mirrored: mirrored,
                canvas: canvas
            )
        )
    }

    private static func insert(
        _ track: AVAssetTrack,
        from start: CMTime,
        duration: CMTime,
        into composition: AVMutableComposition
    ) async throws -> Source {
        guard let target = composition.addMutableTrack(
            withMediaType: track.mediaType,
            preferredTrackID: kCMPersistentTrackID_Invalid
        ) else { throw GhostFailure.exportFailed("The two videos couldn't be combined.") }
        let (natural, transform, available) = try await track.load(.naturalSize, .preferredTransform, .timeRange)
        // A track can start late or end early inside its asset. Keep whatever
        // exists at the instant it belongs to rather than sliding it.
        let usable = CMTimeRange(start: start, duration: duration).intersection(available)
        if !usable.isEmpty {
            try target.insertTimeRange(usable, of: track, at: usable.start - start)
        }
        return Source(trackID: target.trackID, naturalSize: natural, preferredTransform: transform)
    }
}

enum GhostExporter {

    /// Renders the blend to `url`. Cancelling the surrounding task cancels
    /// the export; a failed or cancelled export leaves no file behind.
    static func export(
        _ composite: GhostComposite,
        settings: GhostSettings,
        to url: URL,
        onProgress: @escaping @MainActor (Double) -> Void
    ) async throws {
        try? FileManager.default.removeItem(at: url)
        guard let session = AVAssetExportSession(
            asset: composite.composition,
            presetName: AVAssetExportPresetHighestQuality
        ) else { throw GhostFailure.exportFailed("Couldn't start the export.") }
        session.outputURL = url
        session.outputFileType = .mov
        session.videoComposition = composite.videoComposition(settings: settings)

        try Task.checkCancellation()
        // `cancelExport()` before the export has begun makes the export
        // itself throw an Objective-C exception, so a cancel is only noted
        // here and carried out once the session reports it is running.
        let isCancelled = OSAllocatedUnfairLock(initialState: false)
        let monitor = Task { @MainActor in
            while !Task.isCancelled {
                let hasStarted = session.status == .waiting || session.status == .exporting
                if hasStarted, isCancelled.withLock({ $0 }) { session.cancelExport() }
                onProgress(Double(session.progress))
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
        defer { monitor.cancel() }
        await withTaskCancellationHandler {
            await session.export()
        } onCancel: {
            isCancelled.withLock { $0 = true }
        }

        guard session.status == .completed, !Task.isCancelled else {
            try? FileManager.default.removeItem(at: url)
            if session.status == .cancelled || Task.isCancelled { throw CancellationError() }
            throw GhostFailure.exportFailed(session.error?.localizedDescription ?? "Unknown error.")
        }
    }
}
