import Foundation

/// The coach feedback on this phone, and which clip each report belongs to.
@MainActor
final class CoachFeedbackStore: ObservableObject {

    static let shared = CoachFeedbackStore(fileURL: defaultFileURL)

    nonisolated static var defaultFileURL: URL {
        FileManager.default
            .urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("CoachFeedback", isDirectory: true)
            .appendingPathComponent("feedback.json")
    }

    @Published private(set) var file: CoachFeedbackFile?

    private let fileURL: URL

    init(fileURL: URL) {
        self.fileURL = fileURL
    }

    var reports: [CoachReport] { file?.reports ?? [] }

    /// Reads the saved file, off the main thread: a season is a few
    /// megabytes. Does nothing when a file is already loaded.
    func loadIfNeeded() async {
        guard file == nil else { return }
        let url = fileURL
        let loaded = await Task.detached(priority: .userInitiated) { () -> CoachFeedbackFile? in
            guard let data = try? Data(contentsOf: url) else { return nil }
            return try? CoachFeedbackFile.decode(data)
        }.value
        // An import may have finished while this was reading.
        if file == nil { file = loaded }
    }

    /// Replaces the saved feedback. A file that doesn't parse throws and
    /// leaves what was there alone.
    func importFile(at source: URL) async throws {
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        let destination = fileURL
        file = try await Task.detached(priority: .userInitiated) {
            let data = try Data(contentsOf: source)
            let decoded = try CoachFeedbackFile.decode(data)
            try FileManager.default.createDirectory(
                at: destination.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try data.write(to: destination, options: .atomic)
            return decoded
        }.value
    }

    func report(for clip: DanceClip) -> CoachReport? {
        let timeline = clip.coachTimeline
        guard !reports.isEmpty, timeline != .unknown else { return nil }
        return CoachFeedbackMatcher.report(
            recordedAt: clip.dateAdded,
            duration: timeline == .original ? clip.durationSeconds : nil,
            in: reports
        )
    }
}
