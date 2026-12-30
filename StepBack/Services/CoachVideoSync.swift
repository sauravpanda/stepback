import AVFoundation
import Foundation
import Photos
import SwiftData

/// Brings in the videos behind coach reports that aren't in the Library:
/// from Photos where they exist, otherwise from files a computer has put in
/// `CoachFeedback/Videos`, named after the report.
@MainActor
struct CoachVideoSync {

    struct Outcome: Codable, Equatable {
        var added = 0
        var failed = 0
        /// Reports with no video on this phone yet.
        var missing: [String] = []

        var message: String {
            var parts = ["Added \(added) video\(added == 1 ? "" : "s")."]
            if failed > 0 { parts.append("\(failed) couldn't be loaded; try again on Wi-Fi.") }
            if !missing.isEmpty { parts.append("\(missing.count) not on this phone.") }
            return parts.joined(separator: " ")
        }
    }

    /// Launch argument (`-coachSync YES`) that runs the sync on opening, so
    /// a computer can start it after copying files over.
    static let launchArgument = "coachSync"

    let modelContext: ModelContext
    let store: CoachFeedbackStore
    var folder = CoachFeedbackStore.defaultFileURL.deletingLastPathComponent()

    private var videosFolder: URL { folder.appendingPathComponent("Videos", isDirectory: true) }

    func run(keepLocalCopies: Bool, progress: (String) -> Void = { _ in }) async -> Outcome {
        // iOS suspends the app when the screen locks, which would stop a
        // long import partway.
        let holder = UUID()
        ScreenAwake.set(true, for: holder)
        defer { ScreenAwake.set(false, for: holder) }
        var outcome = Outcome()
        progress("Looking in Photos…")
        let status = await PhotosService().requestAuthorization()
        let clips = (try? modelContext.fetch(FetchDescriptor<DanceClip>())) ?? []
        let present = Set(clips.compactMap { store.report(for: $0)?.id })
        var remaining = store.reports.filter { !present.contains($0.id) }

        if status == .authorized || status == .limited {
            let found = await CoachVideoFinder.find(remaining)
            let importer = ClipImporter(modelContext: modelContext)
            for (index, item) in found.enumerated() {
                progress("Adding \(index + 1) of \(found.count)…")
                do {
                    if try await importer.importAsset(
                        identifier: item.assetIdentifier,
                        title: item.report.title,
                        keepLocalCopy: keepLocalCopies
                    ) { outcome.added += 1 }
                } catch {
                    outcome.failed += 1
                }
            }
            let foundIDs = Set(found.map(\.report.id))
            remaining.removeAll { foundIDs.contains($0.id) }
        }

        let files = copiedVideos()
        for report in remaining {
            guard let file = files[report.id] else {
                outcome.missing.append(report.id)
                continue
            }
            progress("Adding \(report.title)…")
            do {
                try await adopt(file, for: report)
                outcome.added += 1
            } catch {
                outcome.failed += 1
            }
        }
        // For the computer to read: which videos still need copying.
        try? JSONEncoder().encode(outcome)
            .write(to: folder.appendingPathComponent("sync.json"), options: .atomic)
        return outcome
    }

    private func copiedVideos() -> [String: URL] {
        let files = (try? FileManager.default.contentsOfDirectory(
            at: videosFolder, includingPropertiesForKeys: nil
        )) ?? []
        return Dictionary(files.map { ($0.deletingPathExtension().lastPathComponent, $0) }) { first, _ in first }
    }

    /// Moves a copied video into the app's own storage and makes a clip of
    /// it. A file that is cut short or isn't the right video is left alone.
    func adopt(_ file: URL, for report: CoachReport) async throws {
        let duration = try await AVURLAsset(url: file).load(.duration).seconds
        guard abs(duration - report.duration) <= CoachFeedbackMatcher.durationTolerance,
              let recordedAt = report.recordedAt.first else {
            throw OriginalImportError.copyFailed("the file doesn't match the report")
        }
        try OriginalStorage.ensureDirectoryExists()
        let name = "\(UUID().uuidString).\(file.pathExtension)"
        let destination = OriginalStorage.fileURL(name: name)
        try FileManager.default.moveItem(at: file, to: destination)

        let thumbnail = try? await PhotosService().generateThumbnail(for: AVURLAsset(url: destination))
        let clipID = UUID()
        let clip = DanceClip(
            id: clipID,
            title: report.title,
            assetIdentifier: "",
            dateAdded: Date(timeIntervalSince1970: recordedAt),
            thumbnailData: await ThumbnailStore.shared.save(thumbnail, for: clipID),
            durationSeconds: duration
        )
        clip.originalFileName = name
        modelContext.insert(clip)
        try modelContext.save()
    }
}

extension DanceClip {
    /// The app's copy is the only one: there is no Photos original to fall
    /// back on, so releasing "local copies" must leave it alone.
    var existsOnlyInApp: Bool {
        originalFileName != nil && assetIdentifier.isEmpty
    }
}
