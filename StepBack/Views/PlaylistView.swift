import SwiftData
import SwiftUI

/// One routine: the video on top, the patterns in order below it, and the
/// one that's playing picked out. Playing and editing share the screen, so
/// changing the order doesn't mean leaving the music.
struct PlaylistView: View {

    let playlist: Playlist

    @Environment(\.modelContext) private var modelContext
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @StateObject private var player = PlaylistPlayer()
    @State private var isAdding = false
    @State private var editMode: EditMode = .inactive

    var body: some View {
        let items = playlist.orderedItems
        content(items)
            .background(Theme.Color.background.ignoresSafeArea())
            .navigationTitle(playlist.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(Theme.Color.background, for: .navigationBar)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    if !items.isEmpty {
                        Button(editMode.isEditing ? "Done" : "Edit") {
                            withAnimation { editMode = editMode.isEditing ? .inactive : .active }
                        }
                    }
                    Button("Add patterns", systemImage: "plus") { isAdding = true }
                }
            }
            .environment(\.editMode, $editMode)
            .sheet(isPresented: $isAdding) {
                PlaylistPatternPicker { segments in
                    playlist.append(segments, in: modelContext)
                    try? modelContext.save()
                }
                .preferredColorScheme(.dark)
            }
            .keepScreenAwake()
            .onAppear {
                player.onLocalIdentifierRemapped = saveRemappedIdentifier
                player.update(steps: playlist.steps)
                ExternalDisplayCenter.shared.show(.playlist(player))
            }
            .onChange(of: playlist.steps) { _, steps in
                player.update(steps: steps)
            }
            .onChange(of: items.isEmpty) { _, isEmpty in
                if isEmpty { editMode = .inactive }
            }
            .onDisappear {
                ExternalDisplayCenter.shared.hide(player.player)
                player.pause()
            }
    }

    @ViewBuilder
    private func content(_ items: [PlaylistItem]) -> some View {
        if items.isEmpty {
            emptyState
        } else {
            // Landscape has no height to stack the list under the video.
            let layout = verticalSizeClass == .compact
                ? AnyLayout(HStackLayout(spacing: 0))
                : AnyLayout(VStackLayout(spacing: 0))
            layout {
                VStack(spacing: 12) {
                    PlaylistVideo(player: player)
                    PlaylistTransport(player: player)
                }
                .padding(.bottom, 12)
                itemList(items)
            }
        }
    }

    private func itemList(_ items: [PlaylistItem]) -> some View {
        ScrollViewReader { proxy in
            List {
                Section {
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                        PlaylistItemRow(
                            number: index + 1,
                            item: item,
                            isCurrent: item.id == player.queue.currentID,
                            isUnplayable: player.queue.unplayableIDs.contains(item.id),
                            onPlay: { player.play(item.id) }
                        )
                    }
                    .onMove(perform: move)
                    .onDelete(perform: remove)
                } header: {
                    Text(PlaylistFormatter.summary(itemCount: items.count, steps: player.queue.steps))
                        .font(Theme.Font.caption)
                        .foregroundStyle(Theme.Color.textSecondary)
                        .textCase(nil)
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .onChange(of: player.queue.currentID) { _, id in
                guard let id, !editMode.isEditing else { return }
                withAnimation { proxy.scrollTo(id) }
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 20) {
            Text("Nothing in this playlist yet")
                .font(Theme.Font.title)
                .foregroundStyle(Theme.Color.textPrimary)
            ActionPill(title: "Add patterns", systemImage: "plus", tint: .accent) {
                isAdding = true
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Actions

    private func move(from source: IndexSet, to destination: Int) {
        playlist.moveItems(from: source, to: destination)
        try? modelContext.save()
    }

    private func remove(at offsets: IndexSet) {
        playlist.removeItems(at: offsets, in: modelContext)
        try? modelContext.save()
    }

    private func saveRemappedIdentifier(clipID: UUID, identifier: String) {
        for item in playlist.orderedItems {
            if let clip = item.segment?.clip, clip.id == clipID {
                clip.assetIdentifier = identifier
                try? modelContext.save()
                return
            }
        }
    }
}

// MARK: - Video

private struct PlaylistVideo: View {
    @ObservedObject var player: PlaylistPlayer

    var body: some View {
        ZStack {
            Color.black
            PlayerSurface(player: player.player)
            if player.isLoading {
                ProgressView()
            }
        }
        .containerRelativeFrame(.vertical) { height, _ in height * 0.42 }
        .contentShape(Rectangle())
        .onTapGesture { player.togglePlayPause() }
        .accessibilityElement()
        .accessibilityLabel("Video")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { player.togglePlayPause() }
        .overlay(alignment: .topTrailing) {
            TVDisplayControls()
                .padding(10)
        }
    }
}

// MARK: - Transport

private struct PlaylistTransport: View {
    @ObservedObject var player: PlaylistPlayer

    var body: some View {
        VStack(spacing: 10) {
            // Reads the clock while it draws, so playback doesn't redraw
            // the list ten times a second.
            TimelineView(.animation(minimumInterval: 1 / 15, paused: !player.isPlaying)) { _ in
                ProgressView(value: player.progress)
                    .tint(Theme.Color.accent)
            }
            .accessibilityHidden(true)
            HStack(spacing: 28) {
                button("Previous pattern", "backward.end.fill", action: player.skipBackward)
                Button(action: player.togglePlayPause) {
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 24, weight: .bold))
                        .foregroundStyle(.black)
                        .frame(width: 56, height: 56)
                        .background(Theme.Color.accent, in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(player.isPlaying ? "Pause" : "Play")
                button("Next pattern", "forward.end.fill", action: player.skipForward)
            }
            .frame(maxWidth: .infinity)
            .overlay(alignment: .trailing) { repeatButton }
        }
        .padding(.horizontal, 16)
    }

    private func button(_ label: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(player.queue.current == nil ? Theme.Color.textTertiary : Theme.Color.textPrimary)
                .frame(width: 44, height: 44)
        }
        .buttonStyle(.plain)
        .disabled(player.queue.current == nil)
        .accessibilityLabel(label)
    }

    private var repeatButton: some View {
        let mode = player.queue.repeatMode
        return Button(action: player.cycleRepeatMode) {
            Image(systemName: mode == .one ? "repeat.1" : "repeat")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(mode == .off ? Theme.Color.textTertiary : Theme.Color.accent)
                .frame(width: 44, height: 44)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Repeat")
        .accessibilityValue(mode.label)
    }
}

private extension PlaylistRepeat {
    var label: String {
        switch self {
        case .off: "Off"
        case .all: "Whole playlist"
        case .one: "This pattern"
        }
    }
}

// MARK: - Row

private struct PlaylistItemRow: View {
    let number: Int
    let item: PlaylistItem
    let isCurrent: Bool
    let isUnplayable: Bool
    let onPlay: () -> Void

    var body: some View {
        let step = PlaylistStep(item)
        Button(action: onPlay) {
            HStack(spacing: 12) {
                marker
                    .frame(width: 24)
                PatternThumbnail(segment: item.segment)
                VStack(alignment: .leading, spacing: 2) {
                    Text(step?.title ?? "Pattern not available")
                        .font(Theme.Font.bodyEmphasized)
                        .foregroundStyle(isCurrent ? Theme.Color.accent : Theme.Color.textPrimary)
                    Text(detail(step))
                        .font(Theme.Font.caption)
                        .foregroundStyle(Theme.Color.textSecondary)
                }
                .lineLimit(1)
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(step == nil)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
        .listRowBackground(isCurrent ? Theme.Color.accentSoft : Color.clear)
        .listRowSeparatorTint(Theme.Color.divider)
    }

    @ViewBuilder
    private var marker: some View {
        if isCurrent {
            Image(systemName: "waveform")
                .foregroundStyle(Theme.Color.accent)
                .accessibilityLabel("Now playing")
        } else if isUnplayable {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(Theme.Color.speedOrange)
                .accessibilityHidden(true)
        } else {
            Text("\(number)")
                .font(Theme.Font.timestamp)
                .foregroundStyle(Theme.Color.textTertiary)
        }
    }

    private func detail(_ step: PlaylistStep?) -> String {
        guard let step else { return "It may still be syncing" }
        if isUnplayable { return "Couldn't open this video" }
        return [step.clipTitle, PlaylistFormatter.timing(step.endSeconds - step.startSeconds, speed: step.speed)]
            .joined(separator: " · ")
    }
}

/// A pattern's still, or a play glyph when it hasn't got one.
struct PatternThumbnail: View {
    let segment: ClipSegment?

    var body: some View {
        Group {
            if let data = segment?.thumbnailData, let image = UIImage(data: data) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Image(systemName: "play.fill")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(Theme.Color.accent)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Theme.Color.accentSoft)
            }
        }
        .frame(width: 40, height: 40)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .accessibilityHidden(true)
    }
}
