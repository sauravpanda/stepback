import Foundation

/// One playable step of a routine, copied out of the store.
///
/// The player works from these values rather than the models, so a pattern
/// deleted while its routine is playing can't leave the player reading a
/// record that no longer exists.
struct PlaylistStep: Identifiable, Equatable {
    /// The playlist item's id, not the segment's: a routine can play the
    /// same pattern twice.
    let id: UUID
    let title: String
    let clipID: UUID
    let clipTitle: String
    let startSeconds: Double
    let endSeconds: Double
    let speed: Double

    let assetIdentifier: String
    let cloudAssetIdentifier: String?
    let localFileURL: URL?
}

extension PlaylistStep {
    /// Nil when the item has lost its pattern or clip, or has nothing
    /// between its start and end.
    init?(_ item: PlaylistItem) {
        guard let segment = item.segment,
              let clip = segment.clip ?? item.clip,
              segment.durationSeconds > 0
        else { return nil }
        id = item.id
        title = segment.title
        clipID = clip.id
        clipTitle = clip.title
        startSeconds = segment.startSeconds
        endSeconds = segment.endSeconds
        speed = segment.preferredSpeed > 0 ? segment.preferredSpeed : 1
        assetIdentifier = clip.assetIdentifier
        cloudAssetIdentifier = clip.cloudAssetIdentifier
        localFileURL = clip.preferredLocalFileURL
    }
}

enum PlaylistRepeat: CaseIterable {
    case off
    case all
    case one

    var next: PlaylistRepeat {
        switch self {
        case .off: .all
        case .all: .one
        case .one: .off
        }
    }
}

/// Where a routine has got to, and what comes next. Holds no player, so the
/// rules can be tested on their own.
struct PlaylistQueue: Equatable {
    private(set) var steps: [PlaylistStep]
    /// Nil before the routine starts and once it has finished.
    private(set) var currentID: UUID?
    /// Steps whose video wouldn't open. Passed over until picked by hand.
    private(set) var unplayableIDs: Set<UUID> = []
    var repeatMode: PlaylistRepeat = .off

    init(steps: [PlaylistStep] = []) {
        self.steps = steps
    }

    var current: PlaylistStep? {
        steps.first { $0.id == currentID }
    }

    /// The step to load ahead of time, if playback would move on to one.
    var upcoming: PlaylistStep? {
        step(after: currentID, wrapping: repeatMode == .all)
    }

    // MARK: - Moving

    /// Goes to a step chosen by hand, giving one that failed another try.
    @discardableResult
    mutating func select(_ id: UUID) -> PlaylistStep? {
        guard steps.contains(where: { $0.id == id }) else { return nil }
        unplayableIDs.remove(id)
        currentID = id
        return current
    }

    /// Starts from the top, retrying anything that failed last time.
    @discardableResult
    mutating func selectFirst() -> PlaylistStep? {
        unplayableIDs = []
        currentID = steps.first?.id
        return current
    }

    /// What to play when the current step reaches its end. Nil means the
    /// routine is over.
    @discardableResult
    mutating func advanceAfterFinishing() -> PlaylistStep? {
        if repeatMode == .one, let current, !unplayableIDs.contains(current.id) {
            return current
        }
        currentID = step(after: currentID, wrapping: repeatMode == .all)?.id
        return current
    }

    /// The Next button. Repeating one step doesn't hold you on it, and on
    /// the last step the button does nothing unless the routine repeats.
    @discardableResult
    mutating func skipForward() -> PlaylistStep? {
        guard let next = step(after: currentID, wrapping: repeatMode == .all) else { return nil }
        currentID = next.id
        return next
    }

    /// The Previous button. On the first step it starts that step again.
    @discardableResult
    mutating func skipBackward() -> PlaylistStep? {
        guard let index = steps.firstIndex(where: { $0.id == currentID }) else { return nil }
        let playable = { (step: PlaylistStep) in !unplayable(step) }
        if let previous = steps[..<index].last(where: playable) {
            currentID = previous.id
        } else if repeatMode == .all, let last = steps[index...].last(where: playable) {
            currentID = last.id
        }
        return current
    }

    /// Notes that the current step's video wouldn't open and moves past it.
    /// Never comes back to a failed step, so a routine where nothing opens
    /// ends instead of going round for ever.
    @discardableResult
    mutating func advanceAfterFailure() -> PlaylistStep? {
        if let currentID { unplayableIDs.insert(currentID) }
        currentID = step(after: currentID, wrapping: repeatMode == .all)?.id
        return current
    }

    // MARK: - Editing while playing

    /// Takes on an edited routine without losing the place. When the
    /// current step has gone, the next survivor takes over, so removing the
    /// step that's playing moves on rather than starting again.
    mutating func replaceSteps(_ newSteps: [PlaylistStep]) {
        let surviving = Set(newSteps.map(\.id))
        if let currentID, !surviving.contains(currentID) {
            let index = steps.firstIndex { $0.id == currentID } ?? steps.endIndex
            self.currentID = steps[index...].first {
                surviving.contains($0.id) && !unplayableIDs.contains($0.id)
            }?.id
        }
        steps = newSteps
        unplayableIDs.formIntersection(surviving)
    }

    // MARK: - Finding steps

    private func unplayable(_ step: PlaylistStep) -> Bool {
        unplayableIDs.contains(step.id)
    }

    private func step(after id: UUID?, wrapping: Bool) -> PlaylistStep? {
        guard let index = steps.firstIndex(where: { $0.id == id }) else { return nil }
        let rest = Array(steps[(index + 1)...])
        let candidates = wrapping ? rest + steps[...index] : rest
        return candidates.first { !unplayable($0) }
    }
}
