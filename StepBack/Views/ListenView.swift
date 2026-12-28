import SwiftUI

/// The Listen tab: pick a clip, then drill your ear against its beat grid.
///
/// Deliberately a thin picker. Everything else happens on one screen in
/// `ListeningPlayerView`, so there is only ever a single AVPlayer alive in
/// this tab.
struct ListenView: View {

    private let checker = BeatChecker.shared

    var body: some View {
        NavigationStack {
            ListenClipList(checker: checker)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Theme.Color.background.ignoresSafeArea())
                .navigationTitle("Listen")
                .toolbarBackground(Theme.Color.background, for: .navigationBar)
                .toolbarColorScheme(.dark, for: .navigationBar)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        NavigationLink {
                            DrillHistoryView()
                        } label: {
                            Label("Progress", systemImage: "chart.line.uptrend.xyaxis")
                        }
                    }
                }
                .navigationDestination(for: DanceClip.self) { clip in
                    ListeningPlayerView(clip: clip)
                }
        }
    }
}
