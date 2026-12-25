import SwiftUI

extension SettingsKeys {
    /// Whether the Practice player shows the frame ruler under the scrubber.
    static let frameRuler = "frameRuler"
}

/// The Practice scrubber, its frame-ruler toggle and the ruler itself.
struct PracticeScrubber: View {
    @ObservedObject var vm: PracticePlayerViewModel
    let beatTimes: [Double]
    let downbeatIndices: Set<Int>

    /// Off until asked for: the ruler takes height from the video.
    @AppStorage(SettingsKeys.frameRuler) private var rulerShown = false

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 8) {
                PlayerScrubber(
                    currentTime: vm.currentTime,
                    duration: vm.duration,
                    loopStart: vm.loopStart,
                    loopEnd: vm.loopEnd,
                    beatTimes: beatTimes,
                    downbeatIndices: downbeatIndices,
                    onSeek: vm.seek(to:)
                )
                Button {
                    withAnimation(.easeOut(duration: 0.2)) { rulerShown.toggle() }
                } label: {
                    Image(systemName: "ruler")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(rulerShown ? Theme.Color.accent : Theme.Color.textSecondary)
                        .frame(width: 36, height: 32)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(rulerShown ? "Hide frame ruler" : "Show frame ruler")
            }
            if rulerShown {
                FrameRuler(vm: vm, beatTimes: beatTimes, downbeatIndices: downbeatIndices)
                    .transition(.opacity)
            }
        }
    }
}

/// About two seconds either side of the playhead, wide enough to drag by
/// single frames. The playhead stays centred and the strip moves under it.
struct FrameRuler: View {
    @ObservedObject var vm: PracticePlayerViewModel
    let beatTimes: [Double]
    let downbeatIndices: Set<Int>

    @State private var drag: RulerDrag?
    /// Resets even when the system cancels the gesture, unlike `onEnded`.
    @GestureState private var isDragging = false

    private var timeline: FrameTimeline {
        FrameTimeline(duration: vm.duration, frameRate: vm.frameRate)
    }

    var body: some View {
        GeometryReader { geo in
            // The player's own clock while playing: `currentTime` ticks ten
            // times a second, which stutters at this scale.
            TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: !vm.isPlaying)) { _ in
                let time = vm.isPlaying ? vm.precisePlaybackTime : vm.currentTime
                Canvas { context, size in
                    draw(in: &context, size: size, scale: RulerScale(width: size.width, center: time))
                }
            }
            .contentShape(Rectangle())
            .gesture(dragGesture(width: geo.size.width))
        }
        .frame(height: 44)
        .background(Theme.Color.surface)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .onChange(of: isDragging) { _, dragging in
            if !dragging { drag = nil }
        }
        .accessibilityElement()
        .accessibilityLabel("Frame ruler")
        .accessibilityValue(SpeedFormatter.timestamp(vm.currentTime))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: vm.stepForward()
            case .decrement: vm.stepBackward()
            @unknown default: break
            }
        }
    }

    private func dragGesture(width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 2)
            .updating($isDragging) { _, state, _ in state = true }
            .onChanged { value in
                let start = vm.isPlaying ? vm.precisePlaybackTime : vm.currentTime
                var current = drag ?? RulerDrag(startingAt: start, translation: value.translation.width)
                let target = current.update(
                    translation: value.translation.width,
                    scale: RulerScale(width: width, center: start),
                    timeline: timeline
                )
                drag = current
                if vm.isPlaying || target != vm.currentTime { vm.scrub(to: target) }
            }
    }

    // MARK: - Drawing

    private func draw(in context: inout GraphicsContext, size: CGSize, scale: RulerScale) {
        let visible = scale.visibleRange(in: timeline)

        // The clip itself, so running off either end is visible.
        let clipStart = scale.xPosition(of: visible.lowerBound)
        let clipEnd = scale.xPosition(of: visible.upperBound)
        let clipRect = CGRect(x: clipStart, y: 0, width: clipEnd - clipStart, height: size.height)
        context.fill(Path(clipRect), with: .color(Theme.Color.surfaceElevated))

        if let start = vm.loopStart, let end = vm.loopEnd, end > start {
            let from = max(0, scale.xPosition(of: start))
            let to = min(size.width, scale.xPosition(of: end))
            if to > from {
                let region = CGRect(x: from, y: 0, width: to - from, height: size.height)
                context.fill(Path(region), with: .color(Theme.Color.accentSoft))
            }
        }

        var frames = Path()
        for time in scale.frameTicks(in: timeline) {
            frames.addRect(tick(at: scale.xPosition(of: time), width: 1, height: 9, in: size))
        }
        context.fill(frames, with: .color(Theme.Color.textTertiary))

        for (index, time) in beatTimes.enumerated() where visible.contains(time) {
            let isDownbeat = downbeatIndices.contains(index)
            let rect = tick(at: scale.xPosition(of: time), width: 2, height: isDownbeat ? 26 : 18, in: size)
            context.fill(
                Path(rect),
                with: .color(isDownbeat ? Theme.Color.accent : Theme.Color.textSecondary)
            )
        }

        drawMarker("A", at: vm.loopStart, in: &context, size: size, scale: scale)
        drawMarker("B", at: vm.loopEnd, in: &context, size: size, scale: scale)

        let playhead = CGRect(x: size.width / 2 - 1, y: 0, width: 2, height: size.height)
        context.fill(Path(playhead), with: .color(Theme.Color.textPrimary))
    }

    /// A tick standing on the ruler's bottom edge.
    private func tick(at position: CGFloat, width: CGFloat, height: CGFloat, in size: CGSize) -> CGRect {
        CGRect(x: position - width / 2, y: size.height - height, width: width, height: height)
    }

    /// A full-height line with a letter flag. A's flag hangs to the right
    /// and B's to the left, so both sit inside the loop.
    private func drawMarker(
        _ name: String,
        at time: Double?,
        in context: inout GraphicsContext,
        size: CGSize,
        scale: RulerScale
    ) {
        guard let time else { return }
        let position = scale.xPosition(of: time)
        guard position > -20, position < size.width + 20 else { return }
        let line = CGRect(x: position - 1, y: 0, width: 2, height: size.height)
        context.fill(Path(line), with: .color(Theme.Color.accent))
        let flag = CGRect(x: name == "A" ? position : position - 14, y: 0, width: 14, height: 14)
        context.fill(Path(flag), with: .color(Theme.Color.accent))
        context.draw(
            Text(name).font(.system(size: 10, weight: .bold, design: .rounded)).foregroundStyle(.black),
            at: CGPoint(x: flag.midX, y: flag.midY)
        )
    }
}
