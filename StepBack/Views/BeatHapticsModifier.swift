import AVFoundation
import SwiftUI

extension View {
    /// Pulses the beat of `clip` through the phone while `player` plays it
    /// and this view is on screen.
    func beatHaptics(isOn: Bool, clip: DanceClip, player: AVPlayer, limit: Double?) -> some View {
        modifier(BeatHapticsModifier(isOn: isOn, clip: clip, player: player, limit: limit))
    }
}

private struct BeatHapticsModifier: ViewModifier {
    let isOn: Bool
    let clip: DanceClip
    let player: AVPlayer
    let limit: Double?

    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var haptics = BeatHaptics()

    /// The grid is compared as stored, because this runs on every redraw
    /// and decoding it each time would be wasteful.
    private struct Trigger: Equatable {
        let isActive: Bool
        let beatData: Data?
        let anchor: Double?
        let limit: Double?
    }

    func body(content: Content) -> some View {
        content
            .onAppear(perform: update)
            .onChange(of: trigger) { update() }
            .onDisappear { haptics.stop() }
    }

    private var trigger: Trigger {
        Trigger(
            isActive: isOn && scenePhase == .active,
            beatData: clip.beatTimesData,
            anchor: clip.firstDownbeatSeconds,
            limit: limit
        )
    }

    private func update() {
        guard trigger.isActive else {
            haptics.stop()
            return
        }
        let beatTimes = clip.beatTimes
        haptics.update(
            BeatHaptics.Settings(
                isActive: true,
                beatTimes: beatTimes,
                // The 1 of the 8, matching the counter on screen.
                ones: BeatGrid.downbeatIndices(
                    beatTimes: beatTimes,
                    anchor: clip.firstDownbeatSeconds,
                    beatsPerMeasure: PhraseAnchor.countLength
                ),
                limit: limit
            ),
            player: player
        )
    }
}

/// The on/off chip. Absent on devices that can't vibrate, where it could
/// never do anything.
struct BeatHapticsToggle: View {
    /// Kept across clips. Lives here because the switch is only ever in the
    /// player, not in Settings.
    static let storageKey = "listenBeatHaptics"

    @Binding var isOn: Bool
    let isEnabled: Bool

    var body: some View {
        if BeatHaptics.isSupported {
            PlayerToggleChip(
                title: "Feel the beat",
                systemImage: "iphone.radiowaves.left.and.right",
                isOn: isOn,
                isEnabled: isEnabled,
                action: { isOn.toggle() }
            )
            .accessibilityAddTraits(isOn ? .isSelected : [])
        }
    }
}

extension ListeningDrillState {
    /// Where the beat pulse has to stop: at the end of the loop, because
    /// the beat there is the first beat of the next time round, or where
    /// scoring starts, whichever comes first.
    ///
    /// Pulses would give a drill's answer away and blur the haptic each tap
    /// earns, so they only play the user in. Find the One has no lead-in
    /// and gets none.
    func beatPulseLimit(loopEnd: Double?) -> Double? {
        guard phase == .running else { return loopEnd }
        let scoring = plan?.revealUntil ?? 0
        return min(scoring, loopEnd ?? scoring)
    }
}
