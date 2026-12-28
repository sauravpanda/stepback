import AVFoundation
import os
import Photos

/// Where a clip's video can be found. Plain values, so it can leave the
/// main actor.
struct ClipAudioSource: Equatable, Sendable {
    let trimmedFileURL: URL?
    let originalFileURL: URL?
    let assetIdentifier: String
    let cloudAssetIdentifier: String?

    init(clip: DanceClip) {
        trimmedFileURL = clip.trimmedFileURL
        originalFileURL = clip.originalFileURL
        assetIdentifier = clip.assetIdentifier
        cloudAssetIdentifier = clip.cloudAssetIdentifier
    }
}

struct ClipAudio {
    let asset: AVAsset
    /// Set when the stored Photos identifier was stale; worth saving.
    var healedIdentifier: String?
}

enum ClipAudioError: Error, Equatable {
    case missing
    case inCloud
    case noAccess
}

/// Finds a clip's video without downloading it, unless told it may.
///
/// `PhotosService.resolveAVAsset` always allows the download, which is right
/// for a clip someone has just opened and wrong for a pass over the library.
enum ClipAudioLoader {

    static func load(_ source: ClipAudioSource, allowsDownload: Bool) async throws -> ClipAudio {
        // The beat grid is in the trimmed copy's time, so the original
        // can't stand in for it.
        if let trimmed = source.trimmedFileURL {
            guard FileManager.default.fileExists(atPath: trimmed.path) else { throw ClipAudioError.missing }
            return ClipAudio(asset: AVURLAsset(url: trimmed))
        }
        if let original = source.originalFileURL, FileManager.default.fileExists(atPath: original.path) {
            return ClipAudio(asset: AVURLAsset(url: original))
        }
        guard !source.assetIdentifier.isEmpty || source.cloudAssetIdentifier != nil else {
            throw ClipAudioError.missing
        }
        let photos = PhotosService()
        let status = await photos.requestAuthorization()
        guard status == .authorized || status == .limited else { throw ClipAudioError.noAccess }

        if let asset = fetch(source.assetIdentifier) {
            return ClipAudio(asset: try await video(for: asset, allowsDownload: allowsDownload))
        }
        guard let cloudIdentifier = source.cloudAssetIdentifier,
              let healed = photos.localIdentifier(forCloudIdentifier: cloudIdentifier),
              let asset = fetch(healed)
        else { throw ClipAudioError.missing }
        return ClipAudio(
            asset: try await video(for: asset, allowsDownload: allowsDownload),
            healedIdentifier: healed
        )
    }

    private static func fetch(_ identifier: String) -> PHAsset? {
        PHAsset.fetchAssets(withLocalIdentifiers: [identifier], options: nil).firstObject
    }

    private struct Request {
        var id: PHImageRequestID?
        var continuation: CheckedContinuation<AVAsset, Error>?
    }

    /// Cancelling the task cancels the request, so stopping doesn't have to
    /// wait for a download.
    private static func video(for asset: PHAsset, allowsDownload: Bool) async throws -> AVAsset {
        let options = PHVideoRequestOptions()
        options.deliveryMode = .highQualityFormat
        options.isNetworkAccessAllowed = allowsDownload
        options.version = .current

        let manager = PHImageManager.default()
        let request = OSAllocatedUnfairLock(uncheckedState: Request())
        // Photos can call back more than once; taking the continuation out
        // makes sure only the first answer resumes it.
        let finish: @Sendable (Result<AVAsset, Error>) -> Void = { result in
            let continuation = request.withLockUnchecked { state in
                defer { state.continuation = nil }
                return state.continuation
            }
            continuation?.resume(with: result)
        }

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                request.withLockUnchecked { $0.continuation = continuation }
                let id = manager.requestAVAsset(forVideo: asset, options: options) { video, _, info in
                    finish(result(video: video, info: info))
                }
                request.withLockUnchecked { $0.id = id }
                if Task.isCancelled {
                    manager.cancelImageRequest(id)
                    finish(.failure(CancellationError()))
                }
            }
        } onCancel: {
            if let id = request.withLockUnchecked({ $0.id }) { manager.cancelImageRequest(id) }
            finish(.failure(CancellationError()))
        }
    }

    /// Photos' answer, sorted into the reasons a person can act on.
    static func result(video: AVAsset?, info: [AnyHashable: Any]?) -> Result<AVAsset, Error> {
        if let video { return .success(video) }
        if info?[PHImageCancelledKey] as? Bool == true { return .failure(CancellationError()) }
        let error = info?[PHImageErrorKey] as? Error
        if info?[PHImageResultIsInCloudKey] as? Bool == true
            || (error as? PHPhotosError)?.code == .networkAccessRequired {
            return .failure(ClipAudioError.inCloud)
        }
        return .failure(error ?? ClipAudioError.missing)
    }
}
