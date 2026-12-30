import SwiftUI

struct RootView: View {
    @Environment(\.modelContext) private var modelContext
    @AppStorage(SettingsKeys.keepLocalCopies) private var keepLocalCopies = false

    var body: some View {
        TabView {
            LibraryView()
                .listeningTabBarStyle()
                .tabItem { Label("Library", systemImage: "square.grid.2x2") }
            ListenView()
                .listeningTabBarStyle()
                .tabItem { Label("Listen", systemImage: "ear") }
            MetronomeView()
                .listeningTabBarStyle()
                .tabItem { Label("Metronome", systemImage: "metronome") }
            CoachView()
                .listeningTabBarStyle()
                .tabItem { Label("Coach", systemImage: "text.bubble") }
        }
        .tint(Theme.Color.accent)
        .preferredColorScheme(.dark)
        .task {
            await CoachFeedbackStore.shared.loadIfNeeded()
            if UserDefaults.standard.bool(forKey: CoachVideoSync.launchArgument) {
                _ = await CoachVideoSync(modelContext: modelContext, store: .shared)
                    .run(keepLocalCopies: keepLocalCopies)
            }
        }
    }
}

private extension View {
    /// The tab bar defaults to a light material even under
    /// `.preferredColorScheme(.dark)`, which reads as a grey band under the
    /// app's near-black surfaces. Pinning it visible in the theme colour
    /// keeps the chrome continuous with the content.
    func listeningTabBarStyle() -> some View {
        toolbarBackground(Theme.Color.background, for: .tabBar)
            .toolbarBackground(.visible, for: .tabBar)
    }
}

#Preview {
    RootView()
}
