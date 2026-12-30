import AVFoundation
import Foundation
import Photos
import SwiftData

/// Turns a Photos video into a `DanceClip`. Shared by the Library's picker
/// and by the coach feedback screen, which finds its own videos.
@MainActor
struct ClipImporter {

    let modelContext: ModelContext
    var photosService: PhotosServicing = PhotosService()
    var originalImporter = OriginalImportService()

    /// Returns false when the video is already in the Library.
    /// - Parameter title: Used instead of the file name when given.
    @discardableResult
    func importAsset(identifier: String, title: String? = nil, keepLocalCopy: Bool) async throws -> Bool {
        if clipExists(withAssetIdentifier: identifier) {
            return false
        }
        let urlAsset = try await photosService.resolveAVAsset(for: identifier)
        let duration = try await urlAsset.load(.duration).seconds
        let thumbnail = try? await photosService.generateThumbnail(for: urlAsset)
        let creationDate = creationDate(for: identifier) ?? Date()

        // Optionally own the bytes so segments / beat data survive the user
        // deleting the original from Photos. `try?` because failure is
        // non-fatal: we still import with the PHAsset reference rather than
        // blocking the user.
        let originalFileName = keepLocalCopy
            ? try? await originalImporter.importCopy(of: urlAsset)
            : nil

        let clipID = UUID()
        let unsavedThumbnail = await ThumbnailStore.shared.save(thumbnail, for: clipID)
        let clip = DanceClip(
            id: clipID,
            title: title ?? defaultTitle(for: urlAsset, identifier: identifier),
            assetIdentifier: identifier,
            dateAdded: creationDate,
            thumbnailData: unsavedThumbnail,
            durationSeconds: duration.isFinite ? duration : 0
        )
        clip.originalFileName = originalFileName
        clip.cloudAssetIdentifier = photosService.cloudIdentifier(forLocalIdentifier: identifier)
        modelContext.insert(clip)
        try modelContext.save()
        return true
    }

    private func clipExists(withAssetIdentifier identifier: String) -> Bool {
        let descriptor = FetchDescriptor<DanceClip>(
            predicate: #Predicate { $0.assetIdentifier == identifier }
        )
        return (try? modelContext.fetchCount(descriptor)) ?? 0 > 0
    }

    private func creationDate(for assetIdentifier: String) -> Date? {
        let result = PHAsset.fetchAssets(withLocalIdentifiers: [assetIdentifier], options: nil)
        return result.firstObject?.creationDate
    }

    private func defaultTitle(for asset: AVURLAsset, identifier: String) -> String {
        let name = asset.url.deletingPathExtension().lastPathComponent
        if !name.isEmpty, name.lowercased() != "videoclip" {
            return name
        }
        return "Clip \(identifier.prefix(6))"
    }
}

/// Looks in Photos for the videos behind coach reports, using the same
/// recording-time rule as `CoachFeedbackMatcher`.
enum CoachVideoFinder {

    struct Found: Equatable {
        let report: CoachReport
        let assetIdentifier: String
    }

    static func find(_ reports: [CoachReport]) async -> [Found] {
        await Task.detached(priority: .userInitiated) {
            reports.compactMap { report in
                asset(for: report).map { Found(report: report, assetIdentifier: $0.localIdentifier) }
            }
        }.value
    }

    private static func asset(for report: CoachReport) -> PHAsset? {
        for time in report.recordedAt {
            let options = PHFetchOptions()
            options.predicate = NSPredicate(
                format: "mediaType == %d AND creationDate >= %@ AND creationDate <= %@",
                PHAssetMediaType.video.rawValue,
                Date(timeIntervalSince1970: time - CoachFeedbackMatcher.recordingTolerance) as NSDate,
                Date(timeIntervalSince1970: time + CoachFeedbackMatcher.recordingTolerance) as NSDate
            )
            var match: PHAsset?
            PHAsset.fetchAssets(with: options).enumerateObjects { asset, _, stop in
                if abs(asset.duration - report.duration) <= CoachFeedbackMatcher.durationTolerance {
                    match = asset
                    stop.pointee = true
                }
            }
            if let match { return match }
        }
        return nil
    }
}
