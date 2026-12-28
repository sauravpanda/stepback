import AVFoundation
import Combine
import Foundation

/// The link between the phone's Practice screen and a connected TV.
///
/// Two ways a TV shows up:
/// - **A screen** — HDMI adapter or AirPlay *Screen Mirroring*. iOS gives
///   the app an external-display scene, which draws the practice video
///   full screen through a second `AVPlayerLayer` on the phone's own
///   `AVPlayer`: one decode, always in sync, with our layout, mirroring
///   and overlays.
/// - **AirPlay video** — picked from the route button. The TV streams and
///   renders the video itself; only fit/fill (`externalPlaybackVideoGravity`)
///   can be applied, overlays and mirroring can't.
///
/// The Practice and playlist screens register what they are playing; the TV
/// scene reads it.
@MainActor
final class ExternalDisplayCenter: ObservableObject {

    static let shared = ExternalDisplayCenter()

    /// What the TV should show: the video screen open on the phone.
    enum Source {
        case practice(PracticePlayerViewModel, pose: PoseStreamCoordinator, clip: DanceClip)
        case playlist(PlaylistPlayer)

        @MainActor var player: AVPlayer {
            switch self {
            case .practice(let viewModel, _, _): viewModel.player
            case .playlist(let playlist): playlist.player
            }
        }

        /// Whether there are beats and a pose to draw over the picture.
        var hasOverlays: Bool {
            if case .practice = self { true } else { false }
        }
    }

    /// External-display scenes currently connected.
    @Published private(set) var connectedScreenCount = 0
    /// The open screen's player is streaming over AirPlay video.
    @Published private(set) var isAirPlayingVideo = false
    @Published private(set) var source: Source?

    var hasScreen: Bool { connectedScreenCount > 0 }
    /// Any TV at all — when the phone offers the display controls.
    var isTVConnected: Bool { hasScreen || isAirPlayingVideo }

    private let settings: TVDisplaySettings
    private var externalPlaybackObservation: NSKeyValueObservation?
    private var scalingSubscription: AnyCancellable?

    /// `nil` means the shared settings (a default argument can't read the
    /// main-actor `shared` from its nonisolated context).
    init(settings: TVDisplaySettings? = nil) {
        let settings = settings ?? .shared
        self.settings = settings
        scalingSubscription = settings.$scaling.sink { [weak self] scaling in
            self?.source?.player.externalPlaybackVideoGravity = scaling.videoGravity
        }
    }

    // MARK: - Screens

    func screenDidConnect() {
        connectedScreenCount += 1
    }

    func screenDidDisconnect() {
        connectedScreenCount = max(0, connectedScreenCount - 1)
    }

    // MARK: - Source

    func show(_ source: Source) {
        self.source = source
        let player = source.player
        player.externalPlaybackVideoGravity = settings.scaling.videoGravity
        isAirPlayingVideo = player.isExternalPlaybackActive
        externalPlaybackObservation = player.observe(\.isExternalPlaybackActive) { [weak self] player, _ in
            let active = player.isExternalPlaybackActive
            let id = ObjectIdentifier(player)
            Task { @MainActor in self?.airPlayDidChange(active, on: id) }
        }
    }

    /// Changes arrive a moment late, so one from a player that has since
    /// been hidden or replaced must not count for the current one.
    func airPlayDidChange(_ active: Bool, on player: ObjectIdentifier) {
        guard let source, ObjectIdentifier(source.player) == player else { return }
        isAirPlayingVideo = active
    }

    /// Clears the source only if it is still `player`'s: swiping to the
    /// next clip can show the new screen before the old one disappears.
    func hide(_ player: AVPlayer) {
        guard source?.player === player else { return }
        source = nil
        externalPlaybackObservation = nil
        isAirPlayingVideo = false
    }
}
