import AVFoundation
import Photos
import UIKit

/// Makes a clip's thumbnail again from its video, for clips with no file on
/// this device.
enum ThumbnailRegenerator {

    private static let size = CGSize(width: 400, height: 400)

    static func jpeg(for source: ThumbnailSource) async -> Data? {
        let photos = PhotosService()
        for url in localVideos(for: source) {
            if let data = try? await photos.generateThumbnail(for: AVURLAsset(url: url), targetSize: size) {
                return data
            }
        }
        return await photosStill(for: source, photos: photos)
    }

    /// Videos the app holds itself. The original first: it's what the
    /// thumbnail was taken from at import.
    static func localVideos(for source: ThumbnailSource) -> [URL] {
        [
            source.originalFileName.map(OriginalStorage.fileURL(name:)),
            source.trimmedFileName.map(TrimStorage.fileURL(name:))
        ]
        .compactMap { $0 }
        .filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    /// Asks Photos for a still rather than the video: for a video that lives
    /// in iCloud, the video would mean downloading all of it.
    private static func photosStill(for source: ThumbnailSource, photos: PhotosService) async -> Data? {
        let status = await photos.requestAuthorization()
        guard status == .authorized || status == .limited,
              let asset = photoAsset(for: source, photos: photos)
        else { return nil }

        let options = PHImageRequestOptions()
        options.deliveryMode = .highQualityFormat
        options.resizeMode = .exact
        options.isNetworkAccessAllowed = true

        let resume = ResumeOnce()
        let image: UIImage? = await withCheckedContinuation { continuation in
            PHImageManager.default().requestImage(
                for: asset,
                targetSize: size,
                contentMode: .aspectFit,
                options: options
            ) { image, _ in
                resume.run { continuation.resume(returning: image) }
            }
        }
        return image?.jpegData(compressionQuality: 0.7)
    }

    private static func photoAsset(for source: ThumbnailSource, photos: PhotosService) -> PHAsset? {
        if let asset = fetchAsset(source.assetIdentifier) { return asset }
        guard let cloudIdentifier = source.cloudAssetIdentifier,
              let healed = photos.localIdentifier(forCloudIdentifier: cloudIdentifier)
        else { return nil }
        return fetchAsset(healed)
    }

    private static func fetchAsset(_ identifier: String) -> PHAsset? {
        PHAsset.fetchAssets(withLocalIdentifiers: [identifier], options: nil).firstObject
    }
}
