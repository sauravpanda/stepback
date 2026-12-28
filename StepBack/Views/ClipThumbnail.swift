import SwiftUI
import UIKit

/// A clip's thumbnail, filling whatever size it's given, over a placeholder
/// that shows until there is one.
///
/// The clear base matters: it only ever reports the size it was offered,
/// where a filled image would report its overflowing size to the grid and
/// spill over its neighbours.
struct ClipThumbnail<Placeholder: View>: View {
    let clip: DanceClip
    @ViewBuilder let placeholder: Placeholder

    var body: some View {
        Color.clear
            .overlay { placeholder }
            .overlay {
                ClipThumbnailImage(clip: clip, store: .shared)
                    // Taps belong to the button it's drawn in.
                    .allowsHitTesting(false)
            }
            .clipped()
    }
}

/// The image itself, in UIKit so that it can be let go. Lazy grids keep the
/// state and last body of every cell scrolled past, so an image held in
/// `@State` stays in memory, decoded, until the whole grid goes away.
private struct ClipThumbnailImage: UIViewRepresentable {
    let clip: DanceClip
    let store: ThumbnailStore

    func makeUIView(context: Context) -> ClipThumbnailView {
        ClipThumbnailView(clip: clip, store: store)
    }

    func updateUIView(_ view: ClipThumbnailView, context: Context) {
        view.show(clip)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: ClipThumbnailView, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions()
    }
}

/// Holds its image only while it's in a window.
private final class ClipThumbnailView: UIImageView {
    private var clip: DanceClip
    private let store: ThumbnailStore
    private var loading: Task<Void, Never>?

    init(clip: DanceClip, store: ThumbnailStore) {
        self.clip = clip
        self.store = store
        super.init(frame: .zero)
        contentMode = .scaleAspectFill
        clipsToBounds = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func show(_ clip: DanceClip) {
        guard clip !== self.clip else { return }
        self.clip = clip
        if window != nil { load() }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil {
            load()
        } else {
            loading?.cancel()
            image = nil
        }
    }

    private func load() {
        loading?.cancel()
        // From memory where possible, so a cell scrolled back into view has
        // its image in the first frame.
        image = clip.isGone ? nil : store.cachedImage(for: clip.id)
        guard image == nil, !clip.isGone else { return }
        loading = Task { [weak self, clip, store] in
            let loaded = await store.image(for: clip)
            guard !Task.isCancelled else { return }
            self?.image = loaded
        }
    }
}
