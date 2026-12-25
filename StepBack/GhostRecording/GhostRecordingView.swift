import AVFoundation
import SwiftUI
import UIKit

/// Record yourself while the reference plays, check the blend, save it.
struct GhostRecordingView: View {

    @StateObject private var session: GhostRecordingSession
    @State private var confirmsDiscard = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.openURL) private var openURL

    init(reference: GhostReference) {
        _session = StateObject(wrappedValue: GhostRecordingSession(reference: reference))
    }

    var body: some View {
        let isCompact = verticalSizeClass == .compact
        let layout = isCompact ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
        VStack(spacing: 0) {
            header
            layout {
                stage
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .layoutPriority(1)
                GhostControls(session: session)
                    .padding(Theme.Metrics.spacing)
                    .frame(width: isCompact ? 300 : nil)
            }
        }
        .background(Theme.Color.background)
        .task { await session.open() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { session.enterBackground() }
        }
        .onDisappear {
            let session = session
            Task { await session.close() }
        }
        .alert(
            "Ghost Recording",
            isPresented: Binding(get: { session.notice != nil }, set: { if !$0 { session.notice = nil } }),
            presenting: session.notice
        ) { notice in
            if notice.offersSettings { Button("Open Settings", action: openSettings) }
            Button("OK", role: .cancel) {}
        } message: { notice in
            Text(notice.text)
        }
        .confirmationDialog("Discard this recording?", isPresented: $confirmsDiscard, titleVisibility: .visible) {
            Button("Discard", role: .destructive) { dismiss() }
        } message: {
            Text("It hasn't been saved to Photos.")
        }
        // Not `keepScreenAwake()`: Practice is still underneath and keeps the
        // screen on itself, and that modifier would switch it off on return.
        .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
    }

    private var header: some View {
        ZStack {
            Text("Record over clip")
                .font(Theme.Font.bodyEmphasized)
                .foregroundStyle(Theme.Color.textPrimary)
            HStack {
                Button("Close", systemImage: "xmark", action: close)
                    .labelStyle(.iconOnly)
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(Theme.Color.textPrimary)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
                    .buttonStyle(.plain)
                Spacer()
            }
        }
        .padding(.horizontal, Theme.Metrics.tightSpacing)
    }

    @ViewBuilder
    private var stage: some View {
        switch session.phase {
        case .preparing:
            ProgressView("Starting camera…")
                .tint(Theme.Color.accent)
                .foregroundStyle(Theme.Color.textSecondary)
        case .unavailable(let failure):
            unavailable(failure)
        case .ready, .countdown, .recording, .finishing:
            GhostLiveStage(session: session)
        case .review, .exporting, .saved:
            if let still = session.previewStill {
                GhostStillStage(image: still)
            } else {
                GhostReviewStage(player: session.previewPlayer, isEnabled: session.phase != .exporting)
            }
        }
    }

    private func unavailable(_ failure: GhostFailure) -> some View {
        ContentUnavailableView {
            Label("Can't record right now", systemImage: "video.slash")
        } description: {
            Text(failure.localizedDescription)
        } actions: {
            if failure.isFixedInSettings {
                Button("Open Settings", action: openSettings)
                    .buttonStyle(.borderedProminent)
            } else {
                Button("Try Again") { Task { await session.prepare() } }
                    .buttonStyle(.bordered)
            }
        }
        .tint(Theme.Color.accent)
    }

    private func close() {
        switch session.phase {
        case .recording, .finishing, .review, .exporting: confirmsDiscard = true
        default: dismiss()
        }
    }

    private func openSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        openURL(url)
    }
}

// MARK: - Stages

/// The reference with the live camera laid over it, framed as the export
/// will be: the camera fits inside the reference's picture.
private struct GhostLiveStage: View {
    @ObservedObject var session: GhostRecordingSession

    var body: some View {
        GeometryReader { geo in
            let turns = session.reference.quarterTurns
            let frame = VideoFrame.aspectFitRect(videoSize: session.videoSize, in: geo.size, quarterTurns: turns)
            let swapsAxes = turns % 2 == 1
            ZStack {
                PlayerSurface(player: session.referencePlayer.player)
                    .frame(
                        width: swapsAxes ? frame.height : frame.width,
                        height: swapsAxes ? frame.width : frame.height
                    )
                    .rotationEffect(.degrees(Double(turns) * 90))
                GhostSourceView(source: session.source)
                    .opacity(session.settings.opacity)
                if case .countdown(let seconds) = session.phase {
                    Text(seconds, format: .number)
                        .font(.system(size: 140, weight: .black, design: .rounded))
                        .foregroundStyle(Theme.Color.textPrimary)
                        .shadow(radius: 12)
                        .contentTransition(.numericText(countsDown: true))
                        .animation(.snappy, value: seconds)
                        .accessibilityLabel("Starting in \(seconds)")
                }
            }
            .frame(width: frame.width, height: frame.height)
            .clipped()
            .position(x: frame.midX, y: frame.midY)
        }
        .background(Color.black)
        .overlay(alignment: .top) { status }
    }

    @ViewBuilder
    private var status: some View {
        if session.isCameraInterrupted {
            chip("Camera in use elsewhere", systemImage: "video.slash.fill")
        } else if session.phase == .recording {
            chip(SpeedFormatter.timestamp(session.elapsed), systemImage: "record.circle.fill")
        }
    }

    private func chip(_ text: String, systemImage: String) -> some View {
        Label(text, systemImage: systemImage)
            .font(Theme.Font.timestamp)
            .foregroundStyle(Theme.Color.textPrimary)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(Color.black.opacity(0.6), in: Capsule())
            .padding(.top, 10)
    }
}

private struct GhostSourceView: UIViewRepresentable {
    let source: GhostCaptureSource

    func makeUIView(context: Context) -> UIView {
        source.previewView.isUserInteractionEnabled = false
        return source.previewView
    }

    func updateUIView(_ uiView: UIView, context: Context) {}
}

/// The finished blend, looping. Tap to pause.
private struct GhostReviewStage: View {
    let player: AVPlayer
    let isEnabled: Bool
    @State private var isPlaying = false

    var body: some View {
        Button {
            isPlaying ? player.pause() : player.play()
        } label: {
            PlayerSurface(player: player)
                .overlay {
                    if !isPlaying {
                        Image(systemName: "play.fill")
                            .font(.system(size: 28, weight: .bold))
                            .foregroundStyle(Theme.Color.textPrimary)
                            .frame(width: 68, height: 68)
                            .background(Color.black.opacity(0.55), in: Circle())
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .accessibilityLabel(isPlaying ? "Pause preview" : "Play preview")
        .background(Color.black)
        .onAppear { player.play() }
        .onReceive(player.publisher(for: \.timeControlStatus).receive(on: DispatchQueue.main)) {
            isPlaying = $0 != .paused
        }
        .onReceive(
            NotificationCenter.default.publisher(for: .AVPlayerItemDidPlayToEndTime).receive(on: DispatchQueue.main)
        ) { note in
            guard note.object as? AVPlayerItem === player.currentItem else { return }
            player.seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero)
            player.play()
        }
    }
}

private struct GhostStillStage: View {
    let image: UIImage

    var body: some View {
        Image(uiImage: image)
            .resizable()
            .scaledToFit()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.black)
            .overlay(alignment: .top) {
                Text("Live preview isn't available. Saving still works.")
                    .font(Theme.Font.caption)
                    .foregroundStyle(Theme.Color.textPrimary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Color.black.opacity(0.6), in: Capsule())
                    .padding(.top, 10)
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Still of your recording over the clip")
    }
}

// MARK: - Controls

private struct GhostControls: View {
    @ObservedObject var session: GhostRecordingSession

    var body: some View {
        VStack(spacing: Theme.Metrics.spacing) {
            switch session.phase {
            case .preparing, .unavailable:
                EmptyView()
            case .ready:
                opacitySlider
                Picker("Countdown", selection: $session.countdownSeconds) {
                    ForEach([3, 5, 10], id: \.self) { Text("\($0) s countdown").tag($0) }
                }
                .pickerStyle(.segmented)
                primaryButton("Record \(SpeedFormatter.timestamp(session.reference.range.duration.seconds))",
                              systemImage: "record.circle", action: session.startRecording)
                    .disabled(session.isCameraInterrupted)
            case .countdown:
                primaryButton("Cancel", systemImage: "xmark", action: session.stop)
            case .recording:
                primaryButton("Stop", systemImage: "stop.fill", action: session.stop)
            case .finishing:
                ProgressView().tint(Theme.Color.accent)
            case .review, .saved:
                review
            case .exporting:
                ProgressView(value: session.exportProgress) { Text("Exporting…") }
                    .tint(Theme.Color.accent)
                    .foregroundStyle(Theme.Color.textSecondary)
                Button("Cancel", action: session.cancelSave)
                    .foregroundStyle(Theme.Color.textPrimary)
            }
        }
        .font(Theme.Font.body)
    }

    @ViewBuilder
    private var review: some View {
        opacitySlider
        Toggle("Mirror me", isOn: binding(\.mirrored))
            .tint(Theme.Color.accent)
        Toggle("Clip sound", isOn: Binding(
            get: { session.settings.audio == .reference },
            set: { isOn in session.update { $0.audio = isOn ? .reference : .silent } }
        ))
        .tint(Theme.Color.accent)
        HStack(spacing: Theme.Metrics.spacing) {
            Button("Retake", systemImage: "arrow.counterclockwise") { Task { await session.retake() } }
                .buttonStyle(GhostButtonStyle(isPrimary: false))
            if session.phase == .saved {
                Label("Saved to Photos", systemImage: "checkmark.circle.fill")
                    .font(Theme.Font.bodyEmphasized)
                    .foregroundStyle(Theme.Color.speedGreen)
                    .frame(maxWidth: .infinity, minHeight: 48)
            } else {
                primaryButton("Save", systemImage: "square.and.arrow.down", action: session.save)
            }
        }
    }

    private var opacitySlider: some View {
        HStack(spacing: Theme.Metrics.spacing) {
            Text("You")
                .foregroundStyle(Theme.Color.textSecondary)
            Slider(
                value: Binding(
                    get: { session.settings.opacity },
                    set: { value in session.update { $0.setOpacity(value) } }
                ),
                in: GhostSettings.opacityRange
            )
            .tint(Theme.Color.accent)
            .accessibilityLabel("Your opacity")
            Text(session.settings.opacity, format: .percent.precision(.fractionLength(0)))
                .font(Theme.Font.timestamp)
                .foregroundStyle(Theme.Color.textSecondary)
        }
    }

    private func primaryButton(_ title: String, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(title, systemImage: systemImage, action: action)
            .buttonStyle(GhostButtonStyle(isPrimary: true))
    }

    private func binding(_ keyPath: WritableKeyPath<GhostSettings, Bool>) -> Binding<Bool> {
        Binding(
            get: { session.settings[keyPath: keyPath] },
            set: { value in session.update { $0[keyPath: keyPath] = value } }
        )
    }
}

private struct GhostButtonStyle: ButtonStyle {
    let isPrimary: Bool
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Theme.Font.bodyEmphasized)
            .foregroundStyle(isPrimary ? .black : Theme.Color.textPrimary)
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(isPrimary ? Theme.Color.accent : Theme.Color.surfaceElevated, in: Capsule())
            .opacity(isEnabled ? (configuration.isPressed ? 0.7 : 1) : 0.4)
    }
}
