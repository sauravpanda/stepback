import AVFoundation
import Photos
import PhotosUI
import SwiftData
import SwiftUI

struct LibraryView: View {

    @Environment(\.modelContext) private var modelContext
    @Query(sort: \DanceClip.dateAdded, order: .reverse) private var clips: [DanceClip]
    @Query(sort: \Tag.name) private var tags: [Tag]

    @State private var pickerItems: [PhotosPickerItem] = []
    @State private var importState: ImportState = .idle
    @State private var importError: String?
    @State private var section: LibrarySection = .clips
    @State private var collection: LibraryCollection = .all
    @State private var searchText = ""
    /// The clip open in the player. Swiping the video swaps it in place, so
    /// the player is driven by state rather than a `NavigationLink` per cell.
    @State private var openedClip: DanceClip?
    /// Which edge the next player slides in from, set by the swipe.
    @State private var swipeEdge: Edge = .trailing
    /// Whether the open clip was reached by swiping. A swiped-to clip starts
    /// playing on its own; a tapped one waits for play, as it always has.
    @State private var autoplayOpened = false

    @State private var editingClip: DanceClip?
    @State private var isSelecting: Bool = false
    @State private var selectedClipIDs: Set<UUID> = []
    @State private var bulkMovePresented: Bool = false
    @State private var deleteConfirmation: DeleteConfirmation?
    @State private var settingsPresented: Bool = false

    /// Whether import also copies the video into the app sandbox. Off by
    /// default: clips reference the Photos asset and take no extra storage,
    /// at the cost of dying with the Photos original. See `SettingsView`.
    @AppStorage(SettingsKeys.keepLocalCopies) private var keepLocalCopies = false
    /// How the Recently Watched row is ordered. A habit, so it's remembered.
    @AppStorage(SettingsKeys.recentsOrder) private var recentsOrder: WatchOrder = .smart

    private let columns = [GridItem(.adaptive(minimum: 160), spacing: 12)]
    private let photosService: PhotosServicing = PhotosService()
    private let originalImporter = OriginalImportService()

    var body: some View {
        NavigationStack {
            content
                .background(Theme.Color.background.ignoresSafeArea())
                .navigationTitle("Library")
                // The Clips / Playlists switcher sits where the title would. A
                // large title as well comes and goes with the section.
                .navigationBarTitleDisplayMode(.inline)
                .toolbarBackground(Theme.Color.background, for: .navigationBar)
                .toolbarColorScheme(.dark, for: .navigationBar)
                .toolbar { toolbar }
                .navigationDestination(
                    isPresented: Binding(
                        get: { openedClip != nil },
                        set: { if !$0 { openedClip = nil } }
                    )
                ) {
                    PushedScreen {
                        if let clip = openedClip {
                            // Keyed by clip so a swipe builds a fresh player for
                            // the neighbour; the push transition carries it in
                            // from the side the finger came from.
                            PracticeView(
                                clip: clip,
                                neighbors: ClipNeighbors(of: clip, in: filteredClips),
                                onOpenNeighbor: openNeighbor,
                                autoplay: autoplayOpened
                            )
                            .id(clip.id)
                            .transition(.push(from: swipeEdge))
                        }
                    }
                }
                .alert(
                    "Import failed",
                    isPresented: .init(
                        get: { importError != nil },
                        set: { if !$0 { importError = nil } }
                    ),
                    presenting: importError
                ) { _ in
                    Button("OK", role: .cancel) { importError = nil }
                } message: { message in
                    Text(message)
                }
                .onChange(of: pickerItems) { _, newItems in
                    guard !newItems.isEmpty else { return }
                    let items = newItems
                    pickerItems = []
                    Task { await importClips(items) }
                }
                .task {
                    _ = await photosService.requestAuthorization()
                    backfillCloudIdentifiers()
                    removeLegacyEventAlbums()
                }
                .sheet(isPresented: $settingsPresented) {
                    SettingsView()
                        .preferredColorScheme(.dark)
                }
                .sheet(item: $editingClip) { clip in
                    ClipEditView(clip: clip)
                        .preferredColorScheme(.dark)
                }
                .sheet(isPresented: $bulkMovePresented) {
                    BulkMoveToGroupView(clips: actionableClips)
                        .preferredColorScheme(.dark)
                        .onDisappear { exitSelectionMode() }
                }
                .confirmationDialog(
                    deleteConfirmation?.title ?? "",
                    isPresented: .init(
                        get: { deleteConfirmation != nil },
                        set: { if !$0 { deleteConfirmation = nil } }
                    ),
                    presenting: deleteConfirmation
                ) { target in
                    Button("Delete", role: .destructive) { commitDelete(target) }
                    Button("Cancel", role: .cancel) { deleteConfirmation = nil }
                } message: { target in
                    Text(target.message)
                }
        }
    }

    private var selectedClips: [DanceClip] {
        clips.filter { selectedClipIDs.contains($0.id) }
    }

    /// The selected clips Move and Delete act on. A clip the search has
    /// hidden stays selected, but nothing happens to it out of sight.
    private var actionableClips: [DanceClip] {
        selectedClips.filter(search.matches)
    }

    // MARK: - Content

    private var search: LibrarySearch { LibrarySearch(searchText) }

    /// The clips on show: the collection, narrowed by the search. The player
    /// swipes through these too, so it stays within the results.
    private var filteredClips: [DanceClip] {
        let search = search
        return clips.filter { collection.contains($0) && search.matches($0) }
    }

    /// The Recently Watched row for the collection on show, so an album's
    /// row only ever shows that album's clips.
    private var recentClips: [DanceClip] {
        WatchRanking.rank(filteredClips, by: recentsOrder, stats: \.watchStats)
    }

    @ViewBuilder
    private var content: some View {
        if section == .playlists {
            PlaylistsView()
        } else if clips.isEmpty {
            emptyState
        } else {
            VStack(spacing: 0) {
                let shown = filteredClips
                LibraryCollectionBar(albums: tags, clips: clips, selected: $collection)
                LibrarySummaryBar(shown: shown, total: clips.count)
                if shown.isEmpty {
                    emptyResult
                    Spacer()
                } else {
                    grid(shown)
                }
                if isSelecting {
                    bulkActionBar
                }
            }
            .librarySearchField(text: $searchText)
        }
    }

    /// An empty collection says how to fill it, whatever is typed; only a
    /// collection with clips in it can have no results.
    @ViewBuilder
    private var emptyResult: some View {
        if let hint = collection.emptyHint, !clips.contains(where: collection.contains) {
            LibraryCollectionEmptyState(hint: hint)
        } else {
            LibraryNoResultsState(query: searchText, collection: collection)
        }
    }

    private func grid(_ shown: [DanceClip]) -> some View {
        ScrollView {
            if !isSelecting, !search.isActive {
                let recents = recentClips
                if !recents.isEmpty {
                    LibraryRecentsRow(
                        clips: recents,
                        order: $recentsOrder,
                        onOpen: open,
                        onRemove: { hideFromRecents([$0]) },
                        onClear: { hideFromRecents(recents) }
                    )
                }
            }
            LazyVGrid(columns: columns, spacing: 12) {
                ForEach(shown) { clip in
                    clipCell(for: clip)
                }
            }
            .padding(12)
        }
        .scrollDismissesKeyboard(.immediately)
        // One scroll identity per collection and search. Sharing a single
        // ScrollView carried the offset across: scrolled deep into All, a
        // smaller album opened past its own end and showed nothing. A fresh
        // identity starts each list at its top; returning from Practice
        // changes neither, so it keeps its place too.
        .id(LibraryScrollIdentity(collection: collection, terms: search.terms))
    }

    @ViewBuilder
    private func clipCell(for clip: DanceClip) -> some View {
        let isSelected = selectedClipIDs.contains(clip.id)
        if isSelecting {
            Button {
                toggleSelection(clip)
            } label: {
                LibraryCell(
                    clip: clip,
                    selectionState: isSelected ? .selected : .unselected,
                    onEdit: nil,
                    onDelete: nil
                )
            }
            .buttonStyle(.plain)
        } else {
            Button {
                open(clip)
            } label: {
                LibraryCell(
                    clip: clip,
                    selectionState: .hidden,
                    onEdit: { editingClip = clip },
                    onDelete: { deleteConfirmation = .single(clip) },
                    onToggleFavorite: { toggleFavorite(clip) }
                )
            }
            .buttonStyle(.plain)
        }
    }

    private func open(_ clip: DanceClip) {
        autoplayOpened = false
        openedClip = clip
    }

    private func openNeighbor(_ clip: DanceClip, _ direction: PlayerSwipe.Direction) {
        swipeEdge = direction == .toNext ? .trailing : .leading
        autoplayOpened = true
        withAnimation(.easeInOut(duration: 0.28)) {
            openedClip = clip
        }
    }

    private var bulkActionBar: some View {
        let actionable = actionableClips
        return LibraryBulkActionBar(
            count: actionable.count,
            hiddenCount: selectedClips.count - actionable.count,
            onMove: { bulkMovePresented = true },
            onDelete: { deleteConfirmation = .bulk(actionable) }
        )
    }

    private var emptyState: some View {
        VStack(spacing: 20) {
            Image(systemName: "film.stack")
                .font(.system(size: 48, weight: .light))
                .foregroundStyle(Theme.Color.textTertiary)
            Text("Import videos from Photos to start practicing")
                .font(Theme.Font.title)
                .foregroundStyle(Theme.Color.textPrimary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
            importButton
        }
        .padding()
    }
}

extension LibraryView {

    // MARK: - Toolbar

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        if !isSelecting {
            ToolbarItem(placement: .principal) {
                LibrarySectionPicker(section: $section)
            }
        }
        ToolbarItem(placement: .topBarTrailing) {
            if isSelecting {
                Button("Done") { exitSelectionMode() }
                    .fontWeight(.semibold)
                    .foregroundStyle(Theme.Color.accent)
            } else if !clips.isEmpty, section == .clips {
                HStack(spacing: 10) {
                    Button {
                        enterSelectionMode()
                    } label: {
                        Text("Select")
                            .foregroundStyle(Theme.Color.textPrimary)
                    }
                    importButton
                }
            }
        }
        ToolbarItem(placement: .topBarLeading) {
            HStack(spacing: 10) {
                Button {
                    settingsPresented = true
                } label: {
                    Image(systemName: "gearshape")
                        .font(.system(size: 17, weight: .medium))
                        .foregroundStyle(Theme.Color.textPrimary)
                }
                if case .importing(let current, let total) = importState {
                    HStack(spacing: 6) {
                        ProgressView()
                        Text("\(current)/\(total)")
                            .font(Theme.Font.caption)
                            .foregroundStyle(Theme.Color.textSecondary)
                    }
                }
            }
        }
    }

    /// Takes clips out of Recently Watched; their history stays.
    private func hideFromRecents(_ shown: [DanceClip]) {
        let now = Date()
        withAnimation {
            shown.forEach { $0.watchStats.hide(at: now) }
        }
        try? modelContext.save()
    }

    private func toggleFavorite(_ clip: DanceClip) {
        clip.isFavorite.toggle()
        try? modelContext.save()
    }

    private func enterSelectionMode() {
        isSelecting = true
        selectedClipIDs = []
    }

    private func exitSelectionMode() {
        isSelecting = false
        selectedClipIDs = []
    }

    private func toggleSelection(_ clip: DanceClip) {
        if selectedClipIDs.contains(clip.id) {
            selectedClipIDs.remove(clip.id)
        } else {
            selectedClipIDs.insert(clip.id)
        }
    }

    private var importButton: some View {
        PhotosPicker(
            selection: $pickerItems,
            maxSelectionCount: 50,
            matching: .videos,
            preferredItemEncoding: .current,
            photoLibrary: .shared()
        ) {
            Label("Import", systemImage: "plus")
                .labelStyle(.iconOnly)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Theme.Color.accent)
                .padding(8)
                .background(Theme.Color.accentSoft, in: Circle())
        }
        .disabled(importState.isImporting)
    }

    // MARK: - Import

    private func importClips(_ items: [PhotosPickerItem]) async {
        let status = await photosService.requestAuthorization()
        guard status == .authorized || status == .limited else {
            importError = "StepBack needs Photos access to import clips. Enable it in Settings."
            return
        }

        let total = items.count
        importState = .importing(current: 0, total: total)

        var imported = 0
        for (index, item) in items.enumerated() {
            let current = index + 1
            importState = .importing(current: current, total: total)
            do {
                try await importOne(item)
                imported += 1
            } catch {
                importError = "Couldn't import one of \(total) clips: \(error.localizedDescription)"
            }
        }

        importState = .idle
        if imported == 0, importError == nil {
            importError = "No clips imported. Make sure you picked videos, not photos."
        }
    }

    /// The importer used to cluster clips by date into "Event: …" albums.
    /// Nothing creates them any more; this clears out any that are left.
    /// Idempotent, so it's safe to run on every visit.
    private func removeLegacyEventAlbums() {
        if LegacyEventAlbums.remove(from: tags, in: modelContext) > 0 {
            try? modelContext.save()
        }
    }

    private func importOne(_ item: PhotosPickerItem) async throws {
        guard let identifier = item.itemIdentifier else {
            throw LibraryError.missingAssetIdentifier
        }
        if clipExists(withAssetIdentifier: identifier) {
            return
        }
        let urlAsset = try await photosService.resolveAVAsset(for: identifier)
        let duration = try await urlAsset.load(.duration).seconds
        let thumbnail = try? await photosService.generateThumbnail(for: urlAsset)
        let title = defaultTitle(for: urlAsset, identifier: identifier)
        let creationDate = creationDate(for: identifier) ?? Date()

        // Optionally own the bytes so segments / beat data survive the user
        // deleting the original from Photos. `try?` because failure is
        // non-fatal: we still import with the PHAsset reference rather than
        // blocking the user.
        let originalFileName = keepLocalCopies
            ? try? await originalImporter.importCopy(of: urlAsset)
            : nil

        let clipID = UUID()
        let unsavedThumbnail = await ThumbnailStore.shared.save(thumbnail, for: clipID)
        let clip = DanceClip(
            id: clipID,
            title: title,
            assetIdentifier: identifier,
            dateAdded: creationDate,
            thumbnailData: unsavedThumbnail,
            durationSeconds: duration.isFinite ? duration : 0
        )
        clip.originalFileName = originalFileName
        clip.cloudAssetIdentifier = photosService.cloudIdentifier(forLocalIdentifier: identifier)
        modelContext.insert(clip)
        try modelContext.save()
    }

    /// Fills in `cloudAssetIdentifier` for clips imported before the field
    /// existed (or when the mapping failed at import time). Runs once per
    /// library appearance; the loop is a no-op when everything is mapped.
    private func backfillCloudIdentifiers() {
        var changed = false
        for clip in clips where clip.cloudAssetIdentifier == nil {
            if let cloudID = photosService.cloudIdentifier(forLocalIdentifier: clip.assetIdentifier) {
                clip.cloudAssetIdentifier = cloudID
                changed = true
            }
        }
        if changed {
            try? modelContext.save()
        }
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

    // MARK: - Delete

    private func commitDelete(_ target: DeleteConfirmation) {
        switch target {
        case .single(let clip):
            cleanupSandboxFiles(for: clip)
            modelContext.delete(clip)
        case .bulk(let clips):
            for clip in clips {
                cleanupSandboxFiles(for: clip)
                modelContext.delete(clip)
            }
            exitSelectionMode()
        }
        try? modelContext.save()
        deleteConfirmation = nil
    }

    /// Removes the sandboxed original, trim and thumbnail files for a clip.
    /// Safe to call for clips that have none of them.
    private func cleanupSandboxFiles(for clip: DanceClip) {
        ThumbnailStore.shared.delete(for: clip.id)
        if let name = clip.originalFileName {
            OriginalStorage.deleteIfExists(name: name)
        }
        if let name = clip.trimmedFileName {
            TrimStorage.deleteIfExists(name: name)
        }
    }
}

// MARK: - Formatting

enum LibraryFormatter {
    static func duration(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds > 0 else { return "--:--" }
        let whole = Int(seconds.rounded())
        return String(format: "%d:%02d", whole / 60, whole % 60)
    }

    /// Playhead position, where zero is a real reading rather than a missing
    /// one. `duration` renders 0 as "--:--" because a clip of no length is
    /// unknown, but a player parked at the start is genuinely at 0:00.
    static func position(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds > 0 else { return "0:00" }
        return duration(seconds)
    }

    /// Compact date for library cells — "Mar 11" within the current year,
    /// "Mar 11, 2025" for prior years. The cell subtitle is constrained to a
    /// single line, so the verbose default `.date` style overflows.
    static func shortDate(
        _ date: Date,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> String {
        let formatter = DateFormatter()
        formatter.locale = calendar.locale ?? .autoupdatingCurrent
        formatter.timeZone = calendar.timeZone
        let sameYear = calendar.component(.year, from: date)
            == calendar.component(.year, from: now)
        formatter.setLocalizedDateFormatFromTemplate(sameYear ? "MMM d" : "MMM d y")
        return formatter.string(from: date)
    }
}

// MARK: - Supporting types

private enum ImportState: Equatable {
    case idle
    case importing(current: Int, total: Int)

    var isImporting: Bool {
        if case .importing = self { return true }
        return false
    }
}

enum LibraryError: Error, LocalizedError {
    case missingAssetIdentifier

    var errorDescription: String? {
        switch self {
        case .missingAssetIdentifier: "The selected item has no asset identifier."
        }
    }
}

#Preview {
    LibraryView()
        .modelContainer(for: [DanceClip.self, Tag.self, ClipSegment.self], inMemory: true)
}
