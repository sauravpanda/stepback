import SwiftData
import SwiftUI

/// Which half of the Library is on show.
enum LibrarySection: String, CaseIterable, Identifiable {
    case clips = "Clips"
    case playlists = "Playlists"

    var id: Self { self }
}

/// The Clips / Playlists switcher in the Library's navigation bar.
struct LibrarySectionPicker: View {
    @Binding var section: LibrarySection

    var body: some View {
        Picker("Show", selection: $section) {
            ForEach(LibrarySection.allCases) { section in
                Text(section.rawValue).tag(section)
            }
        }
        .pickerStyle(.segmented)
        .fixedSize()
    }
}

/// Every practice playlist, newest first.
struct PlaylistsView: View {

    @Environment(\.modelContext) private var modelContext
    @Query(sort: \Playlist.dateAdded, order: .reverse) private var playlists: [Playlist]

    @State private var opened: Playlist?
    @State private var naming: PlaylistNaming?
    @State private var typedTitle = ""
    @State private var deleting: Playlist?

    var body: some View {
        content
            .navigationDestination(item: $opened) { playlist in
                PlaylistView(playlist: playlist)
            }
            .alert(
                naming?.prompt ?? "",
                isPresented: Binding(get: { naming != nil }, set: { if !$0 { naming = nil } }),
                presenting: naming
            ) { naming in
                TextField("Name", text: $typedTitle)
                Button("Save") { save(naming) }
                Button("Cancel", role: .cancel) {}
            }
            .confirmationDialog(
                deleting.map { "Delete “\($0.title)”?" } ?? "",
                isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                titleVisibility: .visible,
                presenting: deleting
            ) { playlist in
                Button("Delete", role: .destructive) { delete(playlist) }
                Button("Cancel", role: .cancel) {}
            } message: { _ in
                Text("The clips and patterns in it stay in your library.")
            }
    }

    @ViewBuilder
    private var content: some View {
        if playlists.isEmpty {
            emptyState
        } else {
            List {
                Section {
                    ForEach(playlists) { playlist in
                        row(playlist)
                    }
                } header: {
                    newPlaylistButton
                        .textCase(nil)
                        .padding(.bottom, 8)
                }
                .listRowBackground(Theme.Color.surface)
            }
            .scrollContentBackground(.hidden)
        }
    }

    private func row(_ playlist: Playlist) -> some View {
        Button {
            opened = playlist
        } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(playlist.title)
                        .font(Theme.Font.bodyEmphasized)
                        .foregroundStyle(Theme.Color.textPrimary)
                    Text(PlaylistFormatter.summary(itemCount: playlist.orderedItems.count, steps: playlist.steps))
                        .font(Theme.Font.caption)
                        .foregroundStyle(Theme.Color.textSecondary)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.Color.textTertiary)
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .swipeActions {
            // Not `role: .destructive`: that animates the row away before
            // the confirmation has been answered.
            Button("Delete") { deleting = playlist }
                .tint(.red)
            Button("Rename") { startRenaming(playlist) }
                .tint(Theme.Color.surfaceElevated)
        }
        .contextMenu {
            Button("Rename", systemImage: "pencil") { startRenaming(playlist) }
            Button("Delete", systemImage: "trash", role: .destructive) { deleting = playlist }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 20) {
            Image(systemName: "list.and.film")
                .font(.system(size: 48, weight: .light))
                .foregroundStyle(Theme.Color.textTertiary)
                .accessibilityHidden(true)
            Text("Line up patterns from different clips and practice them in one go")
                .font(Theme.Font.title)
                .foregroundStyle(Theme.Color.textPrimary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
            newPlaylistButton
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var newPlaylistButton: some View {
        ActionPill(title: "New playlist", systemImage: "plus", tint: .accent) {
            typedTitle = ""
            naming = .new
        }
    }

    // MARK: - Actions

    private func startRenaming(_ playlist: Playlist) {
        typedTitle = playlist.title
        naming = .rename(playlist)
    }

    private func save(_ naming: PlaylistNaming) {
        switch naming {
        case .new:
            let playlist = Playlist(title: Playlist.title(from: typedTitle))
            modelContext.insert(playlist)
            opened = playlist
        case .rename(let playlist):
            playlist.title = Playlist.title(from: typedTitle)
        }
        try? modelContext.save()
    }

    private func delete(_ playlist: Playlist) {
        modelContext.delete(playlist)
        try? modelContext.save()
    }
}

/// What the name alert is for.
private enum PlaylistNaming {
    case new
    case rename(Playlist)

    var prompt: String {
        switch self {
        case .new: "New playlist"
        case .rename: "Rename playlist"
        }
    }
}
