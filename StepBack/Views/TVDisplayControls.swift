import AVKit
import SwiftUI
import UIKit

/// The player's TV buttons: an AirPlay route picker to start and stop
/// sending to a TV, plus — while one is connected — a menu for how the TV
/// shows the video. Sized and styled like the beat toggle beside it.
/// Nothing shows when there's no TV and no AirPlay device nearby.
struct TVDisplayControls: View {
    @ObservedObject private var center = ExternalDisplayCenter.shared
    @ObservedObject private var settings = TVDisplaySettings.shared
    @StateObject private var routes = AirPlayRouteDetector()

    var body: some View {
        HStack(spacing: 8) {
            if center.isTVConnected {
                displayMenu
            }
            if routes.routesAvailable || center.isAirPlayingVideo {
                RoutePickerButton()
                    .frame(width: 34, height: 34)
                    .background(Color.black.opacity(0.55), in: Circle())
                    .accessibilityLabel("AirPlay")
            }
        }
        .onAppear { routes.setEnabled(true) }
        .onDisappear { routes.setEnabled(false) }
    }

    private var displayMenu: some View {
        Menu {
            Picker("Picture", selection: $settings.scaling) {
                ForEach(TVDisplayScaling.allCases) { scaling in
                    Text(scaling.title).tag(scaling)
                }
            }
            if center.hasScreen {
                Toggle("Mirror", isOn: $settings.mirrored)
                if center.source?.hasOverlays == true {
                    Toggle("Beats & Phrases", isOn: $settings.showBeats)
                    Toggle("Pose", isOn: $settings.showPose)
                }
            } else {
                // AirPlay video: the TV renders the stream itself, so only
                // fit/fill reaches it.
                Text("For mirroring and overlays on the TV, use Screen Mirroring or a cable.")
            }
        } label: {
            Image(systemName: "tv")
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(.black)
                .frame(width: 34, height: 34)
                .background(Theme.Color.accent, in: Circle())
        }
        .accessibilityLabel("TV display options")
    }
}

/// Whether any AirPlay device is reachable. Detection costs power, so it
/// only runs while the player is on screen.
@MainActor
private final class AirPlayRouteDetector: ObservableObject {
    @Published private(set) var routesAvailable = false
    private let detector = AVRouteDetector()
    private nonisolated(unsafe) var observer: NSObjectProtocol?

    init() {
        observer = NotificationCenter.default.addObserver(
            forName: .AVRouteDetectorMultipleRoutesDetectedDidChange,
            object: detector,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    deinit {
        if let observer {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    func setEnabled(_ enabled: Bool) {
        detector.isRouteDetectionEnabled = enabled
        refresh()
    }

    private func refresh() {
        routesAvailable = detector.multipleRoutesDetected
    }
}

/// `AVRoutePickerView` for SwiftUI, prioritising video devices so TVs are
/// listed first.
private struct RoutePickerButton: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let picker = AVRoutePickerView()
        picker.prioritizesVideoDevices = true
        picker.tintColor = UIColor(Theme.Color.textPrimary)
        picker.activeTintColor = UIColor(Theme.Color.accent)
        return picker
    }

    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
}
