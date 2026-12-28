import AVFoundation
import Combine
import Foundation

/// How the picture fills the TV.
enum TVDisplayScaling: String, CaseIterable, Identifiable {
    /// The whole picture, letterboxed where its shape differs from the TV's.
    case fit
    /// Edge to edge, cropping whatever overhangs.
    case fill

    var id: String { rawValue }

    var title: String {
        switch self {
        case .fit: "Fit"
        case .fill: "Fill"
        }
    }

    /// The equivalent gravity for AirPlay video, where the TV renders the
    /// stream itself and our layout never runs.
    var videoGravity: AVLayerVideoGravity {
        switch self {
        case .fit: .resizeAspect
        case .fill: .resizeAspectFill
        }
    }
}

/// The phone-side choices for how the TV shows the practice video.
///
/// Shared by the phone's controls and the TV's scene, and persisted in
/// `UserDefaults` so the same TV gets the same setup next session. Each
/// property writes through on change; `defaults` is injectable for tests.
@MainActor
final class TVDisplaySettings: ObservableObject {

    static let shared = TVDisplaySettings()

    @Published var scaling: TVDisplayScaling {
        didSet { defaults.set(scaling.rawValue, forKey: SettingsKeys.tvScaling) }
    }
    /// Flip left-right, so the dancer on the TV moves like a mirror image.
    @Published var mirrored: Bool {
        didSet { defaults.set(mirrored, forKey: SettingsKeys.tvMirrored) }
    }
    /// Beat and phrase-change overlay on the TV, independent of the phone's.
    @Published var showBeats: Bool {
        didSet { defaults.set(showBeats, forKey: SettingsKeys.tvShowBeats) }
    }
    /// Pose skeleton on the TV while pose detection is running.
    @Published var showPose: Bool {
        didSet { defaults.set(showPose, forKey: SettingsKeys.tvShowPose) }
    }

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        scaling = defaults.string(forKey: SettingsKeys.tvScaling)
            .flatMap { TVDisplayScaling(rawValue: $0) } ?? .fit
        mirrored = Self.bool(SettingsKeys.tvMirrored, in: defaults, default: false)
        showBeats = Self.bool(SettingsKeys.tvShowBeats, in: defaults, default: true)
        showPose = Self.bool(SettingsKeys.tvShowPose, in: defaults, default: true)
    }

    /// `bool(forKey:)` reads both stored Bools and "YES"/"1" strings (e.g.
    /// launch arguments); only a missing key falls back to `fallback`.
    private static func bool(_ key: String, in defaults: UserDefaults, default fallback: Bool) -> Bool {
        defaults.object(forKey: key) == nil ? fallback : defaults.bool(forKey: key)
    }
}

/// Where the picture goes on the TV. Pure geometry, so it is testable
/// without a screen.
enum TVDisplayLayout {

    /// The picture's rectangle on a screen of `screen` size, after
    /// `quarterTurns` of rotation. For `.fill` it overhangs the screen on
    /// one axis; the caller clips.
    static func pictureRect(
        videoSize: CGSize,
        in screen: CGSize,
        quarterTurns: Int,
        scaling: TVDisplayScaling
    ) -> CGRect {
        switch scaling {
        case .fit:
            VideoFrame.aspectFitRect(videoSize: videoSize, in: screen, quarterTurns: quarterTurns)
        case .fill:
            VideoFrame.aspectFillRect(videoSize: videoSize, in: screen, quarterTurns: quarterTurns)
        }
    }

    /// The size to lay the unrotated video out at, so that rotating it by
    /// `quarterTurns` lands exactly on `pictureRect`.
    static func unrotatedSize(of picture: CGSize, quarterTurns: Int) -> CGSize {
        isQuarterTurnOdd(quarterTurns)
            ? CGSize(width: picture.height, height: picture.width)
            : picture
    }

    /// The part of the picture actually on screen — where overlays meant
    /// to sit on the video belong.
    static func visibleRect(of picture: CGRect, in screen: CGSize) -> CGRect {
        let visible = picture.intersection(CGRect(origin: .zero, size: screen))
        return visible.isNull ? CGRect(origin: .zero, size: screen) : visible
    }

    /// How much to enlarge overlays drawn at phone size, so they read from
    /// across a room: a TV has one point per pixel or so, and its screen is
    /// several times further away. Narrow pictures get less, to leave the
    /// beat lane some length.
    static func overlayScale(for visible: CGSize) -> CGFloat {
        max(1, min(visible.height / 432, visible.width / 320))
    }

    private static func isQuarterTurnOdd(_ quarterTurns: Int) -> Bool {
        ((quarterTurns % 2) + 2) % 2 == 1
    }
}
