import SwiftUI

/// Content for a `navigationDestination`, held by reference so that handing
/// it back unchanged costs nothing.
///
/// While a screen is being pushed, the navigation stack hands it back on
/// every layout pass and relies on SwiftUI seeing that it's the same. For a
/// type as large as `PracticeView`, SwiftUI works out how to compare values
/// in the background the first time one appears, and until that's done it
/// treats every value as changed. So on the first open after a cold launch
/// the player redrew on every pass, each redraw updated the navigation bar,
/// and that asked for another pass: the app froze until the background work
/// finished. A single reference needs no such work.
struct PushedScreen<Content: View>: View {
    private final class Storage {
        let content: Content

        init(_ content: Content) {
            self.content = content
        }
    }

    private let storage: Storage

    /// Each new value is new content: build one when the screen should
    /// update, as the owner's `body` does, and it redraws once.
    init(@ViewBuilder content: () -> Content) {
        storage = Storage(content())
    }

    var body: some View {
        storage.content
    }
}
