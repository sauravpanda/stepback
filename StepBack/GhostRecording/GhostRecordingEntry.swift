import AVFoundation
import SwiftUI

extension View {
    /// Adds the "record yourself over this clip" button to the corner of
    /// the practice video, and the screen it opens.
    func ghostRecordingEntry(vm: PracticePlayerViewModel, clip: DanceClip) -> some View {
        modifier(GhostRecordingEntry(vm: vm, clip: clip))
    }
}

private struct GhostRecordingEntry: ViewModifier {
    // Not observed: only read when tapped, so playback ticks don't
    // re-render the video container.
    let vm: PracticePlayerViewModel
    let clip: DanceClip
    @State private var reference: GhostReference?

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .topTrailing) {
                Button("Record yourself over this clip", systemImage: "person.crop.rectangle.badge.plus", action: open)
                    .labelStyle(.iconOnly)
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(Theme.Color.textPrimary)
                    .frame(width: 34, height: 34)
                    .background(Color.black.opacity(0.55), in: Circle())
                    .contentShape(Circle())
                    .buttonStyle(.plain)
                    .padding(10)
                    // Clears the beat-overlay toggle in the same corner.
                    .padding(.top, clip.hasBeatAnalysis ? 44 : 0)
            }
            .fullScreenCover(item: $reference) {
                // Off first, so handlers can't stack up if Practice's own
                // `onAppear` also ran.
                vm.disableNowPlaying()
                vm.enableNowPlaying(for: clip)
            } content: { reference in
                GhostRecordingView(reference: reference)
                    .preferredColorScheme(.dark)
            }
    }

    private func open() {
        guard let asset = vm.player.currentItem?.asset else { return }
        vm.pause()
        // Otherwise a headphone play button would start this player
        // underneath the recording.
        vm.disableNowPlaying()
        reference = GhostReference(
            asset: asset,
            range: GhostReference.range(
                playhead: vm.precisePlaybackTime,
                duration: vm.duration,
                loopStart: vm.loopStart,
                loopEnd: vm.loopEnd
            ),
            quarterTurns: vm.rotationQuarterTurns
        )
    }
}
