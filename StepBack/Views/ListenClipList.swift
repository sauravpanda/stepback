import SwiftData
import SwiftUI
import UIKit

/// The Listen tab's list: the check card, a filter by how sure the "1" is,
/// and the clips.
///
/// Holds the clip query itself, so a check saving a clip every few seconds
/// redraws this and not `ListenView`, which would hand a new player to the
/// navigation stack while someone is listening.
struct ListenClipList: View {
    let checker: BeatChecker

    @Query(sort: \DanceClip.dateAdded, order: .reverse) private var clips: [DanceClip]
    @State private var filter: PhraseConfidence?
    @State private var isVisible = false

    var body: some View {
        if clips.isEmpty {
            emptyState
        } else {
            list(BeatCheckSummary(clips: clips, log: checker.log))
        }
    }

    private func list(_ summary: BeatCheckSummary) -> some View {
        ScrollView {
            LazyVStack(spacing: 8) {
                intro
                BeatCheckCard(summary: summary, checker: checker)
                PhraseConfidenceFilterBar(total: clips.count, counts: summary.counts, selected: $filter)
                let shown = clips.filter { filter == nil || $0.phraseStanding == filter }
                if shown.isEmpty, let filter {
                    LibraryCollectionEmptyState(hint: "No clips are “\(filter.title)” right now.")
                }
                ForEach(shown) { clip in
                    NavigationLink(value: clip) {
                        ListeningClipRow(clip: clip, note: checker.log.note(for: clip))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        // A locked phone suspends the app, and the check with it. Set again
        // on every clip because a closing player turns it off on its way out.
        .onAppear {
            isVisible = true
            if checker.isRunning { UIApplication.shared.isIdleTimerDisabled = true }
        }
        .onDisappear {
            isVisible = false
            if checker.isRunning { UIApplication.shared.isIdleTimerDisabled = false }
        }
        .onChange(of: checker.progress) { _, progress in
            if isVisible { UIApplication.shared.isIdleTimerDisabled = progress != nil }
        }
    }

    private var intro: some View {
        Text("Pick a track. It finds the beat and starts counting on its own.")
            .font(Theme.Font.caption)
            .foregroundStyle(Theme.Color.textTertiary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.bottom, 4)
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "ear")
                .font(.system(size: 40, weight: .light))
                .foregroundStyle(Theme.Color.textTertiary)
            Text("Nothing to listen to yet")
                .font(Theme.Font.title)
                .foregroundStyle(Theme.Color.textPrimary)
            Text("Import a clip in the Library tab. Any clip with audio works — the beat grid is found for you.")
                .font(Theme.Font.caption)
                .foregroundStyle(Theme.Color.textSecondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 40)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Filter

/// All, then one chip per level of trust, shakiest first: those are the
/// ones worth finding. Same words and colours as the player's badge.
struct PhraseConfidenceFilterBar: View {
    let total: Int
    let counts: [PhraseConfidence: Int]
    @Binding var selected: PhraseConfidence?

    private static let levels: [PhraseConfidence] = [.unsure, .fairlySure, .sure, .notChecked]

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chip(nil, count: total)
                ForEach(Self.levels, id: \.self) { level in
                    chip(level, count: counts[level] ?? 0)
                }
            }
        }
        .padding(.vertical, 4)
    }

    private func chip(_ level: PhraseConfidence?, count: Int) -> some View {
        let isSelected = selected == level
        let tint = level?.tint ?? .white
        let label = level?.title ?? "All"
        return Button {
            selected = level
        } label: {
            HStack(spacing: 6) {
                if let level {
                    Image(systemName: level.symbol)
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(isSelected ? .black : tint)
                        // The tick would announce the chip as selected.
                        .accessibilityHidden(true)
                }
                Text(label)
                    .font(.system(.footnote, design: .rounded, weight: .semibold))
                Text("\(count)")
                    .font(.system(.footnote, design: .monospaced))
                    .foregroundStyle(isSelected ? .black.opacity(0.6) : Theme.Color.textTertiary)
            }
            .foregroundStyle(isSelected ? .black : Theme.Color.textPrimary)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Capsule().fill(isSelected ? tint : Theme.Color.surfaceElevated))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(label), \(count) clip\(count == 1 ? "" : "s")")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

// MARK: - Row

struct ListeningClipRow: View {
    let clip: DanceClip
    /// Why the clip has no score, when a check has been tried.
    var note: BeatCheckNote?

    var body: some View {
        HStack(spacing: 12) {
            thumbnail
            VStack(alignment: .leading, spacing: 4) {
                Text(clip.title)
                    .font(Theme.Font.bodyEmphasized)
                    .foregroundStyle(Theme.Color.textPrimary)
                    .lineLimit(1)
                HStack(spacing: 6) {
                    if let bpm = clip.bpm, bpm > 0 {
                        Text("\(Int(bpm.rounded())) BPM")
                            .font(.system(.caption2, design: .rounded, weight: .bold))
                            .foregroundStyle(Theme.Color.accent)
                        Text("·")
                            .font(Theme.Font.caption)
                            .foregroundStyle(Theme.Color.textTertiary)
                    }
                    Text(LibraryFormatter.duration(clip.durationSeconds))
                        .font(Theme.Font.caption)
                        .foregroundStyle(Theme.Color.textTertiary)
                }
                standing
            }
            Spacer()
            Image(systemName: "chevron.right")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.Color.textTertiary)
        }
        .padding(10)
        .background(Theme.Color.surface, in: RoundedRectangle(cornerRadius: Theme.Metrics.cornerRadius))
    }

    private var standing: some View {
        let confidence = clip.phraseStanding
        return HStack(spacing: 4) {
            Image(systemName: confidence.symbol).accessibilityHidden(true)
            Text(note.map { "\(confidence.title) · \($0.rowLabel)" } ?? confidence.title)
        }
        .font(.system(.caption2, design: .rounded, weight: .semibold))
        .foregroundStyle(confidence.tint)
        .lineLimit(1)
    }

    private var thumbnail: some View {
        ZStack {
            Theme.Color.surfaceElevated
            ClipThumbnail(clip: clip) {
                Image(systemName: "music.note")
                    .font(.system(size: 18, weight: .light))
                    .foregroundStyle(Theme.Color.textTertiary)
            }
        }
        .frame(width: 64, height: 64)
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }
}
