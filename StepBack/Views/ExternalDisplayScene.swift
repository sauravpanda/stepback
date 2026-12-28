import AVFoundation
import SwiftUI
import UIKit

/// Hands external-display sessions (HDMI, AirPlay Screen Mirroring) their
/// own scene instead of letting iOS mirror the phone UI letterboxed. Every
/// other role falls through to SwiftUI's `WindowGroup`.
///
/// iOS 17 to 26 ask here. From iOS 27 the scene only comes to an app that
/// has registered for it: see `ExternalDisplayRegistration`.
final class StepBackAppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        configurationForConnecting connectingSceneSession: UISceneSession,
        options: UIScene.ConnectionOptions
    ) -> UISceneConfiguration {
        let role = connectingSceneSession.role
        let configuration = UISceneConfiguration(name: nil, sessionRole: role)
        if role == .windowExternalDisplayNonInteractive {
            configuration.delegateClass = ExternalDisplaySceneDelegate.self
        }
        return configuration
    }
}

/// Asks iOS 27 and later for the TV's scene, for as long as the app's main
/// window is up. Earlier versions offer the scene unasked.
struct ExternalDisplayRegistration: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> UIViewController {
        let controller = UIViewController()
        controller.view.isUserInteractionEnabled = false
        controller.view.backgroundColor = .clear
        // The API came with the iOS 27 SDK (Swift 6.4); CI builds with an
        // older one.
        #if compiler(>=6.4)
        if #available(iOS 27.0, *) {
            let configuration = UISceneConfiguration(name: nil, sessionRole: .windowExternalDisplayNonInteractive)
            configuration.delegateClass = ExternalDisplaySceneDelegate.self
            _ = controller.registerSceneAccessory(.externalNonInteractive(sceneConfiguration: configuration))
        }
        #endif
        return controller
    }

    func updateUIViewController(_ controller: UIViewController, context: Context) {}
}

/// Owns the TV's window for as long as the screen is connected.
final class ExternalDisplaySceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?

    func scene(
        _ scene: UIScene,
        willConnectTo session: UISceneSession,
        options connectionOptions: UIScene.ConnectionOptions
    ) {
        guard let windowScene = scene as? UIWindowScene else { return }
        let window = UIWindow(windowScene: windowScene)
        let host = UIHostingController(rootView: TVDisplayRootView())
        host.view.backgroundColor = .black
        window.rootViewController = host
        // Shown but never made key: the phone keeps the keyboard and focus.
        window.isHidden = false
        self.window = window
        ExternalDisplayCenter.shared.screenDidConnect()
    }

    func sceneDidDisconnect(_ scene: UIScene) {
        window?.rootViewController = nil
        window = nil
        ExternalDisplayCenter.shared.screenDidDisconnect()
    }
}

/// The TV's whole UI: the video when a clip or playlist is open on the phone,
/// a quiet title card otherwise.
struct TVDisplayRootView: View {
    @ObservedObject private var center = ExternalDisplayCenter.shared

    var body: some View {
        ZStack {
            Color.black
            switch center.source {
            case .practice(let viewModel, let pose, let clip):
                TVPracticeVideo(vm: viewModel, pose: pose, clip: clip)
                    // A new clip is a new player: rebuild rather than reuse.
                    .id(ObjectIdentifier(viewModel))
            case .playlist(let playlist):
                TVPlaylistVideo(player: playlist.player)
                    .id(ObjectIdentifier(playlist))
            case nil:
                VStack(spacing: 20) {
                    Text("StepBack")
                        .font(.system(size: 96, weight: .bold, design: .rounded))
                        .foregroundStyle(Theme.Color.textPrimary)
                    Text("Open a clip on your phone to practice on the big screen.")
                        .font(.system(size: 44, design: .rounded))
                        .foregroundStyle(Theme.Color.textSecondary)
                        .multilineTextAlignment(.center)
                }
                .padding(40)
            }
        }
        .ignoresSafeArea()
        .preferredColorScheme(.dark)
    }
}

/// A routine's video. Patterns come from different clips, so the layer
/// fits each one to the screen itself.
struct TVPlaylistVideo: View {
    let player: AVPlayer
    @ObservedObject private var settings = TVDisplaySettings.shared

    var body: some View {
        PlayerSurface(player: player, gravity: settings.scaling.videoGravity, attachesLast: true)
            .scaleEffect(x: settings.mirrored ? -1 : 1, y: 1)
    }
}

/// The practice video, edge to edge on the TV, sharing the phone's
/// `AVPlayer` through a second layer — one decode, always in sync.
struct TVPracticeVideo: View {
    @ObservedObject var vm: PracticePlayerViewModel
    @ObservedObject var pose: PoseStreamCoordinator
    let clip: DanceClip
    @ObservedObject private var settings = TVDisplaySettings.shared

    var body: some View {
        GeometryReader { geo in
            let quarterTurns = vm.rotationQuarterTurns
            let picture = TVDisplayLayout.pictureRect(
                videoSize: vm.videoSize,
                in: geo.size,
                quarterTurns: quarterTurns,
                scaling: settings.scaling
            )
            let unrotated = TVDisplayLayout.unrotatedSize(of: picture.size, quarterTurns: quarterTurns)
            ZStack {
                // The frame has the video's exact shape, so `.resizeAspect`
                // fills it and the pose overlay's own aspect-fit lands on
                // the same pixels in both fit and fill.
                if vm.isReady {
                    PlayerSurface(player: vm.player, attachesLast: true)
                }
                if settings.showPose, pose.isActive {
                    PoseOverlay(
                        pose: pose.pose,
                        imageSize: pose.imageSize,
                        poseAge: pose.poseAge,
                        debugCandidates: []
                    )
                }
            }
            .frame(width: unrotated.width, height: unrotated.height)
            .rotationEffect(.degrees(Double(quarterTurns) * 90))
            // After rotation, so the flip is left-right as seen on the TV.
            .scaleEffect(x: settings.mirrored ? -1 : 1, y: 1)
            .position(x: picture.midX, y: picture.midY)

            if settings.showBeats, clip.hasBeatAnalysis {
                // Not mirrored: the counts have to stay readable.
                let visible = TVDisplayLayout.visibleRect(of: picture, in: geo.size)
                let scale = TVDisplayLayout.overlayScale(for: visible.size)
                PracticeBeatOverlay(vm: vm, clip: clip)
                    .frame(width: visible.width / scale, height: visible.height / scale, alignment: .bottom)
                    .scaleEffect(scale)
                    .position(x: visible.midX, y: visible.midY)
                    .allowsHitTesting(false)
            }
        }
        .clipped()
    }
}
