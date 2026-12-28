import SwiftUI

/// "Check all my clips": starts the check, shows how far it has got, and
/// afterwards says what it left alone and why.
struct BeatCheckCard: View {
    let summary: BeatCheckSummary
    let checker: BeatChecker

    @State private var asksToStart = false
    @State private var asksToReplace = false
    @State private var asksToDownload = false

    var body: some View {
        if let progress = checker.progress {
            card { running(progress) }
        } else if !summary.toCheck.isEmpty || !summary.noted.isEmpty {
            card { idle }
        }
    }

    private func card(@ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 10, content: content)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(Theme.Color.surface, in: RoundedRectangle(cornerRadius: Theme.Metrics.cornerRadius))
    }

    // MARK: - Running

    @ViewBuilder
    private func running(_ progress: BeatChecker.Progress) -> some View {
        HStack {
            Text("Checking clips")
                .font(Theme.Font.bodyEmphasized)
                .foregroundStyle(Theme.Color.textPrimary)
            Spacer()
            Text("\(progress.done) of \(progress.total)")
                .font(Theme.Font.timestamp)
                .foregroundStyle(Theme.Color.textSecondary)
        }
        ProgressView(value: Double(progress.done), total: Double(progress.total))
            .tint(Theme.Color.accent)
        HStack {
            Text(progress.isStopping ? "Stopping after this clip…" : progress.title)
                .font(Theme.Font.caption)
                .foregroundStyle(Theme.Color.textTertiary)
                .lineLimit(1)
            Spacer()
            action("Cancel") { checker.cancel() }
                .disabled(progress.isStopping)
        }
    }

    // MARK: - Idle

    @ViewBuilder
    private var idle: some View {
        if !summary.toCheck.isEmpty {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Check all my clips")
                        .font(Theme.Font.bodyEmphasized)
                        .foregroundStyle(Theme.Color.textPrimary)
                    Text("\(clipCount(summary.toCheck.count)) left to check. Finds the beat and says how sure it is of the 1.")
                        .font(Theme.Font.caption)
                        .foregroundStyle(Theme.Color.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                startButton
                    .confirmationDialog(startTitle, isPresented: $asksToStart, titleVisibility: .visible) {
                        startButtons
                    } message: {
                        Text(
                            "Your own 1s are safe. A clip that already has a grid only gets a score, "
                                + "and only if the detector agrees with it. Keep the app open while it runs."
                        )
                    }
            }
        }
        ForEach(BeatCheckNote.allCases, id: \.self) { note in
            if let clips = summary.noted[note] {
                noteRow(note, clips: clips)
            }
        }
    }

    private var startButton: some View {
        Button {
            asksToStart = true
        } label: {
            Text("Check")
                .font(.system(.footnote, design: .rounded, weight: .bold))
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(Theme.Color.accent, in: Capsule())
                .padding(.vertical, 6)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var startTitle: String { "Check \(clipCount(summary.toCheck.count))?" }

    @ViewBuilder
    private var startButtons: some View {
        Button("Check all \(summary.toCheck.count)") { checker.start(summary.toCheck) }
        if !summary.withoutGrid.isEmpty, summary.withoutGrid.count < summary.toCheck.count {
            Button("Only the \(summary.withoutGrid.count) with no beat grid") {
                checker.start(summary.withoutGrid)
            }
        }
        Button("Cancel", role: .cancel) {}
    }

    // MARK: - What was left alone

    private func noteRow(_ note: BeatCheckNote, clips: [DanceClip]) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: note.symbol)
                .font(Theme.Font.caption)
                .foregroundStyle(Theme.Color.textTertiary)
                .frame(width: 18)
                .accessibilityHidden(true)
            Text("\(clipCount(clips.count)): \(note.explanation)")
                .font(Theme.Font.caption)
                .foregroundStyle(Theme.Color.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            switch note {
            case .different: replaceButton(clips)
            case .inCloud: downloadButton(clips)
            default: EmptyView()
            }
        }
    }

    private func replaceButton(_ clips: [DanceClip]) -> some View {
        action("Replace…") { asksToReplace = true }
            .confirmationDialog(
                "Replace the beats and the 1 on \(clipCount(clips.count))?",
                isPresented: $asksToReplace,
                titleVisibility: .visible
            ) {
                Button("Replace \(clips.count)", role: .destructive) {
                    checker.start(clips, options: .init(replacesDifferent: true))
                }
                Button("Keep them", role: .cancel) {}
            } message: {
                Text(
                    "The app can't tell whether you changed these or an older version made them. "
                        + "Anything you set by hand on them is lost, and this can't be undone."
                )
            }
    }

    private func downloadButton(_ clips: [DanceClip]) -> some View {
        action("Download…") { asksToDownload = true }
            .confirmationDialog(
                "Download \(clipCount(clips.count)) from iCloud?",
                isPresented: $asksToDownload,
                titleVisibility: .visible
            ) {
                Button("Download and check \(clips.count)") {
                    checker.start(clips, options: .init(allowsDownload: true))
                }
                Button("Not now", role: .cancel) {}
            } message: {
                Text("Photos downloads each whole video, which can be a lot of data. Best on Wi-Fi.")
            }
    }

    private func action(_ title: String, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            Text(title)
                .font(.system(.caption, design: .rounded, weight: .semibold))
                .foregroundStyle(Theme.Color.accent)
                .padding(8)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .fixedSize()
        // The padding is for fingers, not for the eye.
        .padding(-8)
    }

    private func clipCount(_ count: Int) -> String {
        count == 1 ? "1 clip" : "\(count) clips"
    }
}

extension BeatCheckNote {

    /// Follows "3 clips: ".
    var explanation: String {
        switch self {
        case .setByHand: "you set the 1 yourself. Left alone."
        case .different: "the beats differ from what the detector finds now. Left alone."
        case .inCloud: "the video is only in iCloud."
        case .missing: "the video can't be found."
        case .noAccess: "StepBack isn't allowed to see your videos. Change that in the Settings app."
        case .noSound: "the video has no sound."
        case .noBeat: "no clear beat found."
        case .failed: "the sound couldn't be read."
        }
    }

    /// Beside "Not checked" on a clip's row.
    var rowLabel: String {
        switch self {
        case .setByHand: "your 1"
        case .different: "different beats"
        case .inCloud: "in iCloud"
        case .missing: "video missing"
        case .noAccess: "no access"
        case .noSound: "no sound"
        case .noBeat: "no clear beat"
        case .failed: "unreadable"
        }
    }

    var symbol: String {
        switch self {
        case .setByHand: "hand.tap"
        case .different: "arrow.triangle.2.circlepath"
        case .inCloud: "icloud.and.arrow.down"
        case .missing: "questionmark.video"
        case .noAccess: "lock"
        case .noSound: "speaker.slash"
        case .noBeat: "waveform.slash"
        case .failed: "exclamationmark.triangle"
        }
    }
}
