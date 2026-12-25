import AVFoundation
import Foundation
import Photos

/// Temporary files for ghost recording. Each take gets its own folder so
/// throwing one away is a single delete, and leftovers from a crash are
/// swept the next time the screen opens.
struct GhostStorage {

    /// Left free for the system and the rest of the app.
    static let reserveBytes: Int64 = 200_000_000
    /// Camera file (~1 MB/s at 1080p) plus the export (~2–3 MB/s).
    static let bytesPerSecond: Int64 = 4_000_000

    let root: URL
    /// Injected so tests can pretend the phone is full.
    let availableBytes: () -> Int64?

    init(
        root: URL = FileManager.default.temporaryDirectory
            .appendingPathComponent("GhostRecordings", isDirectory: true),
        availableBytes: @escaping () -> Int64? = Self.systemAvailableBytes
    ) {
        self.root = root
        self.availableBytes = availableBytes
    }

    struct Take: Equatable {
        let directory: URL
        var captureURL: URL { directory.appendingPathComponent("camera.mov") }
        var exportURL: URL { directory.appendingPathComponent("StepBack ghost.mov") }
    }

    func makeTake() throws -> Take {
        let directory = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return Take(directory: directory)
    }

    func delete(_ take: Take) {
        try? FileManager.default.removeItem(at: take.directory)
    }

    func deleteEverything() {
        try? FileManager.default.removeItem(at: root)
    }

    /// Unknown free space counts as enough: refusing to record because the
    /// system wouldn't say is worse than finding out while recording.
    func hasRoom(forSeconds seconds: Double) -> Bool {
        guard let available = availableBytes() else { return true }
        return available >= Self.reserveBytes + Int64(max(0, seconds)) * Self.bytesPerSecond
    }

    static func systemAvailableBytes() -> Int64? {
        let values = try? FileManager.default.temporaryDirectory.resourceValues(
            forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey]
        )
        if let important = values?.volumeAvailableCapacityForImportantUsage, important > 0 { return important }
        return values?.volumeAvailableCapacity.map(Int64.init)
    }
}

// MARK: - Saving to Photos

protocol GhostVideoSaving: Sendable {
    /// Asks for add-only access if it hasn't been decided yet.
    func requestAccess() async -> Bool
    func save(videoAt url: URL) async throws
}

struct GhostPhotosSaver: GhostVideoSaving {
    func requestAccess() async -> Bool {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        return status == .authorized || status == .limited
    }

    func save(videoAt url: URL) async throws {
        try await PHPhotoLibrary.shared().performChanges {
            let request = PHAssetCreationRequest.forAsset()
            request.addResource(with: .video, fileURL: url, options: nil)
        }
    }
}

// MARK: - Audio session

enum GhostAudioSession {
    /// Puts back what `StepBackApp` sets at launch. Recording never changes
    /// the category (no microphone), but a phone call deactivates the
    /// session and nothing else in the app would bring it back.
    /// Off the main thread because `setActive` blocks on IPC.
    static func restore() {
        DispatchQueue.global(qos: .userInitiated).async {
            let session = AVAudioSession.sharedInstance()
            try? session.setCategory(.playback, mode: .moviePlayback)
            try? session.setActive(true)
        }
    }
}
