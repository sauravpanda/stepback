import SwiftData
import SwiftUI

/// Picks saved patterns from any clip. They are added in the order they
/// were tapped, which is the order the routine will play them.
struct PlaylistPatternPicker: View {

    let onAdd: ([ClipSegment]) -> Void

    @Environment(\.dismiss) private var dismiss
    @Query(sort: \DanceClip.dateAdded, order: .reverse) private var clips: [DanceClip]
    @State private var picked: [ClipSegment] = []
    @State private var searchText = ""

    var body: some View {
        NavigationStack {
            content
                .background(Theme.Color.background.ignoresSafeArea())
                .navigationTitle("Add patterns")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { dismiss() }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button(picked.isEmpty ? "Add" : "Add \(picked.count)") {
                            onAdd(picked)
                            dismiss()
                        }
                        .disabled(picked.isEmpty)
                    }
                }
        }
    }

    @ViewBuilder
    private var content: some View {
        if clips.allSatisfy(\.segments.isEmpty) {
            ContentUnavailableView(
                "No patterns yet",
                systemImage: "scissors",
                description: Text(
                    "Turn on “Show trim and pattern tools” in Settings, then open a clip, set A and B, and save a pattern."
                )
            )
        } else {
            let groups = PatternGroup.groups(from: clips, matching: LibrarySearch(searchText))
            List {
                ForEach(groups) { group in
                    Section(group.clip.title) {
                        ForEach(group.segments) { segment in
                            row(segment)
                        }
                    }
                }
                .listRowBackground(Theme.Color.surface)
            }
            .scrollContentBackground(.hidden)
            .overlay {
                if groups.isEmpty { ContentUnavailableView.search(text: searchText) }
            }
            .searchable(
                text: $searchText,
                placement: .navigationBarDrawer(displayMode: .always),
                prompt: "Patterns, clips, albums"
            )
            .autocorrectionDisabled()
        }
    }

    private func row(_ segment: ClipSegment) -> some View {
        let position = picked.firstIndex(of: segment)
        return Button {
            if let position {
                picked.remove(at: position)
            } else {
                picked.append(segment)
            }
        } label: {
            HStack(spacing: 12) {
                PatternThumbnail(segment: segment)
                VStack(alignment: .leading, spacing: 2) {
                    Text(segment.title)
                        .font(Theme.Font.bodyEmphasized)
                        .foregroundStyle(Theme.Color.textPrimary)
                    Text(PlaylistFormatter.timing(segment.durationSeconds, speed: segment.preferredSpeed))
                        .font(Theme.Font.caption)
                        .foregroundStyle(Theme.Color.textSecondary)
                }
                Spacer()
                Image(systemName: position.map { "\($0 + 1).circle.fill" } ?? "circle")
                    .font(.system(size: 22))
                    .foregroundStyle(position == nil ? Theme.Color.textTertiary : Theme.Color.accent)
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(position == nil ? [] : .isSelected)
        .accessibilityValue(position.map { "Number \($0 + 1)" } ?? "")
    }
}

/// A clip with the patterns of it that match the search.
struct PatternGroup: Identifiable {
    let clip: DanceClip
    let segments: [ClipSegment]

    var id: UUID { clip.id }

    /// Clips without patterns are left out. The words can be spread over
    /// the pattern's own name and its clip's details.
    static func groups(from clips: [DanceClip], matching search: LibrarySearch) -> [PatternGroup] {
        clips.compactMap { clip in
            let clipFields = [clip.title, clip.notes] + clip.tags.map(\.name)
            let segments = clip.segments
                .filter { search.matches(fields: clipFields + [$0.title, $0.notes]) }
                .sorted { ($0.orderIndex, $0.startSeconds) < ($1.orderIndex, $1.startSeconds) }
            return segments.isEmpty ? nil : PatternGroup(clip: clip, segments: segments)
        }
    }
}
