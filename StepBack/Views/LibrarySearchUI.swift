import SwiftUI

/// What the grid's scroll position belongs to. A new collection or a new
/// set of search words is a different list, and starts at its own top.
struct LibraryScrollIdentity: Hashable {
    let collection: LibraryCollection
    let terms: [String]
}

extension View {
    /// The Library's search field, always on show under the title.
    func librarySearchField(text: Binding<String>) -> some View {
        searchable(
            text: text,
            placement: .navigationBarDrawer(displayMode: .always),
            prompt: "Titles, notes, albums"
        )
        // Move names and people's names aren't in the dictionary.
        .autocorrectionDisabled()
        .modifier(KeepsToolbarWhileSearching())
    }
}

/// Searching normally hides the navigation bar, and Select with it, so there
/// would be no way to select from the results.
private struct KeepsToolbarWhileSearching: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 17.1, *) {
            content.searchPresentationToolbarBehavior(.avoidHidingContent)
        } else {
            content
        }
    }
}

extension LibraryCollection {
    /// Where a fruitless search looked, for collections that leave some of
    /// the library out. Nil for `.all`.
    var searchScopeHint: String? {
        switch self {
        case .all: nil
        case .favorites: "Only Favorites were searched. Choose All to search every video."
        case .album: "Only this album was searched. Choose All to search every video."
        case .unfiled: "Only videos with no album were searched. Choose All to search every video."
        }
    }
}

/// Shown in place of the grid when the collection has clips but the search
/// matches none of them.
struct LibraryNoResultsState: View {
    let query: String
    let collection: LibraryCollection

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 36, weight: .light))
                .foregroundStyle(Theme.Color.textTertiary)
                .accessibilityHidden(true)
            Text("No results for “\(query.trimmingCharacters(in: .whitespacesAndNewlines))”")
                .font(Theme.Font.title)
                .foregroundStyle(Theme.Color.textPrimary)
                .lineLimit(3)
            Text(collection.searchScopeHint ?? "No title, note or album name matches.")
                .font(Theme.Font.body)
                .foregroundStyle(Theme.Color.textSecondary)
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal, 32)
        .padding(.top, 48)
        .frame(maxWidth: .infinity)
    }
}
