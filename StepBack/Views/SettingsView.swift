import SwiftData
import SwiftUI

enum SettingsKeys {
    static let keepLocalCopies = "keepLocalCopies"
    /// How finely the Listen tab counts — a habit rather than a per-clip
    /// fact, so it is a preference rather than a stored model attribute.
    static let countSubdivision = "countSubdivision"
    /// Whether the Practice player draws beats and phrase changes over the
    /// video. Remembered across clips for the same reason as the count.
    static let beatOverlay = "beatOverlayOnVideo"
    /// Whether the Practice player shows the Trim and Save-pattern row.
    static let showTrimTools = "showTrimTools"
    /// How the Library's Recently Watched row is ordered.
    static let recentsOrder = "recentsOrder"
    /// How the TV (external display or AirPlay screen) shows the video:
    /// see `TVDisplaySettings`. Remembered across sessions, since the
    /// same TV in the same room wants the same setup every time.
    static let tvScaling = "tvDisplayScaling"
    static let tvMirrored = "tvDisplayMirrored"
    static let tvShowBeats = "tvDisplayShowBeats"
    static let tvShowPose = "tvDisplayShowPose"
    /// The Metronome tab's tempo and count. Kept apart from the Listen
    /// tab's count: the metronome opens on the swung triple, which would be
    /// a surprising default to impose on a song.
    static let metronomeBPM = "metronomeBPM"
    static let metronomeSubdivision = "metronomeSubdivision"
}

/// App settings: whether imports copy video bytes into the sandbox, plus a
/// one-shot way to release the copies that already exist.
struct SettingsView: View {

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Query private var clips: [DanceClip]

    @AppStorage(SettingsKeys.keepLocalCopies) private var keepLocalCopies = false
    @AppStorage(SettingsKeys.showTrimTools) private var showTrimTools = false

    @State private var copiesBytes: Int64 = 0
    @State private var removeCopiesConfirmation = false

    private var clipsWithCopies: [DanceClip] {
        clips.filter { $0.originalFileName != nil && !$0.existsOnlyInApp }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    NavigationLink("Coach Feedback") { CoachFeedbackView() }
                } footer: {
                    Text("Notes from wcs-analyzer, shown on the clips they're about.")
                }

                Section {
                    Toggle("Keep local video copies", isOn: $keepLocalCopies)
                } footer: {
                    Text(
                        """
                        Off: imported clips reference the video in your Photos \
                        library — no extra storage, and renaming or moving it \
                        in Photos is fine, but deleting it there breaks the clip.
                        On: imports also copy the video into StepBack so clips \
                        survive Photos deletions.
                        """
                    )
                }

                Section {
                    Toggle("Show trim and pattern tools", isOn: $showTrimTools)
                } footer: {
                    Text("Adds the Trim and Save-pattern row under the scrubber in Practice. Off gives the video more room.")
                }

                if !clipsWithCopies.isEmpty {
                    Section {
                        LabeledContent(
                            "Local copies",
                            value: "\(clipsWithCopies.count) clip\(clipsWithCopies.count == 1 ? "" : "s") · \(formattedBytes)"
                        )
                        Button("Remove All Local Copies", role: .destructive) {
                            removeCopiesConfirmation = true
                        }
                    } footer: {
                        Text(
                            """
                            Clips fall back to their Photos originals. Any clip \
                            whose original was deleted from Photos will stop \
                            playing. Trimmed versions are kept.
                            """
                        )
                    }
                }

                Section {
                } footer: {
                    Text(
                        """
                        Clip metadata (patterns, beats, groups) syncs through \
                        iCloud when StepBack is built with the iCloud \
                        capability enabled.
                        """
                    )
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.Color.background)
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                        .fontWeight(.semibold)
                }
            }
            .onAppear { copiesBytes = OriginalStorage.totalBytes() }
            .confirmationDialog(
                "Remove all local video copies?",
                isPresented: $removeCopiesConfirmation
            ) {
                Button("Remove Copies", role: .destructive) { removeAllCopies() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Frees \(formattedBytes). Clips will play from your Photos library instead.")
            }
        }
    }

    private var formattedBytes: String {
        ByteCountFormatter.string(fromByteCount: copiesBytes, countStyle: .file)
    }

    private func removeAllCopies() {
        for clip in clipsWithCopies {
            if let name = clip.originalFileName {
                OriginalStorage.deleteIfExists(name: name)
            }
            clip.originalFileName = nil
        }
        try? modelContext.save()
        copiesBytes = OriginalStorage.totalBytes()
    }
}

#Preview {
    SettingsView()
        .preferredColorScheme(.dark)
}
