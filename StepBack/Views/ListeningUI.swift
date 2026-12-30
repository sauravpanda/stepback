import SwiftUI
import UIKit

// MARK: - Phrase counter

/// The big count readout. `isRevealed` is what makes Count It Out work —
/// the drill hides the number and the dancer has to keep the count
/// internally, so the view still knows the position but refuses to show it.
///
/// It only ever shows the beat number. Flashing "e & a" here swapped the
/// largest thing on screen up to eight times a second at dance tempos —
/// too fast to read, and it pulled the eye off the beat. The subdivision
/// lives in the `CountLane` underneath instead.
struct PhraseCounter: View {
    let position: Int?
    let phraseLength: Int
    let isRevealed: Bool
    let pulseID: Int

    @State private var scale: CGFloat = 1.0

    /// Fixed so the block never changes height. The counter redraws every
    /// frame while playing, and anything with a variable intrinsic size here
    /// shoves the whole screen around several times a second.
    private static let numberHeight: CGFloat = 84
    private static let captionHeight: CGFloat = 16

    var body: some View {
        VStack(spacing: 2) {
            Text(display)
                .font(.system(size: 76, weight: .black, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(numberColor)
                // The pulse's animation is for the size; fading between
                // digits would blur the count and wake the shader compiler.
                .transaction { $0.animation = nil }
                .scaleEffect(scale)
                .frame(height: Self.numberHeight)
                .frame(maxWidth: .infinity)
            Text(caption)
                .font(Theme.Font.caption)
                .foregroundStyle(Theme.Color.textTertiary)
                .frame(height: Self.captionHeight)
        }
        .onChange(of: pulseID) { _, _ in
            withAnimation(.easeOut(duration: 0.05)) { scale = 1.1 }
            withAnimation(.easeIn(duration: 0.18).delay(0.05)) { scale = 1.0 }
        }
    }

    private var numberColor: Color {
        isRevealed ? Theme.Color.textPrimary : Theme.Color.textTertiary
    }

    private var display: String {
        guard isRevealed, let position else { return "–" }
        return "\(position)"
    }

    private var caption: String {
        isRevealed ? "of \(phraseLength)" : "counting blind"
    }
}

// MARK: - Count lane

/// The count scrolling toward a fixed "now" line: every beat labelled with
/// its number, every subdivision with its syllable.
///
/// This replaced a row of dots that lit up on the slot you were already
/// in. That said where the beat *had been* — too late to step to, and too
/// small to read from where you'd be dancing. Here each step slides in a
/// couple of seconds early, so the eye can watch the "a" coming and the
/// foot can meet it as it crosses the line. Nothing blinks: the motion is
/// continuous, which keeps it readable at dance tempos. Marks swell as
/// they near the line, so the landing is visible without a flash.
///
/// Built from ordinary shapes rather than a `Canvas`, whose first use can
/// freeze the app while a shader compiles; see `EnergyStrip`.
struct CountLane: View {
    let beatTimes: [Double]
    /// Index of a beat counted "1"; nil before the downbeat is placed.
    let anchorIndex: Int?
    let countLength: Int
    let subdivision: CountSubdivision
    /// Off during Count It Out: the marks still scroll, but carry no
    /// numbers and no accent on the 1, so the count stays yours to keep.
    let isRevealed: Bool
    let time: Double
    var phrasing: CountPhrasing = .pairs

    /// Weighted forward, like the Practice lane: what's coming is what
    /// you're aiming for. 2.4s is about five beats at 120 BPM.
    static let past: Double = 0.6
    static let future: Double = 2.4
    static let height: CGFloat = 96
    /// Below this many points between subdivisions, only the stepped ones
    /// keep a label — "e & a" at a fast tempo crowds into a smear.
    static let minLabelSpacing: CGFloat = 14

    var body: some View {
        GeometryReader { proxy in
            let pointsPerSecond = proxy.size.width / (Self.past + Self.future)
            let nowX = Self.past * pointsPerSecond
            let slotSpacing = CountLaneGeometry.slotSpacing(
                beatTimes: beatTimes, near: time, perBeat: subdivision.perBeat
            ) * pointsPerSecond
            ZStack {
                ForEach(visibleMarks, id: \.time) { mark in
                    markView(
                        mark,
                        x: nowX + (mark.time - time) * pointsPerSecond,
                        labelsSubdivisions: slotSpacing >= Self.minLabelSpacing
                    )
                }
                Capsule()
                    .fill(Theme.Color.textPrimary)
                    .frame(width: 3, height: Self.height)
                    .position(x: nowX, y: Self.height / 2)
            }
        }
        // Every frame places the marks afresh. The counter above animates
        // its pulse, and borrowing that animation would drag them behind
        // the sound.
        .transaction { $0.animation = nil }
        .frame(height: Self.height)
        .background(Theme.Color.surface, in: RoundedRectangle(cornerRadius: Theme.Metrics.cornerRadius))
        .clipShape(RoundedRectangle(cornerRadius: Theme.Metrics.cornerRadius))
        .accessibilityHidden(true)
    }

    private var visibleMarks: [CountLaneMark] {
        CountLaneGeometry.marks(
            beatTimes: beatTimes,
            in: (time - Self.past)...(time + Self.future),
            subdivision: subdivision,
            anchorIndex: anchorIndex,
            countLength: countLength,
            phrasing: phrasing
        )
    }

    @ViewBuilder
    private func markView(_ mark: CountLaneMark, x: CGFloat, labelsSubdivisions: Bool) -> some View {
        let style = style(for: mark, labelsSubdivisions: labelsSubdivisions)
        let delta = mark.time - time
        let opacity = delta < -0.05 ? 0.3 : 1.0
        // Grows over the last quarter-second before the line and shrinks
        // after it — a swell rather than a flash.
        let swell = 1 + 0.35 * max(0, 1 - abs(delta) / 0.25)
        let tickHeight = Self.height * style.heightFraction
        Capsule()
            .fill(style.color.opacity(opacity))
            .frame(width: style.width * swell, height: tickHeight)
            .position(x: x, y: Self.height - tickHeight / 2)
        if let label = style.label {
            Text(label)
                .font(.system(size: style.fontSize, weight: .black, design: .rounded))
                .foregroundStyle(style.color.opacity(opacity))
                .fixedSize()
                .scaleEffect(swell)
                .position(x: x, y: Self.height - tickHeight - style.fontSize * 0.75 - 2)
        }
    }

    private struct MarkStyle {
        var color: Color
        var heightFraction: CGFloat
        var width: CGFloat
        var fontSize: CGFloat
        var label: String?
    }

    private func style(for mark: CountLaneMark, labelsSubdivisions: Bool) -> MarkStyle {
        switch mark.kind {
        case .beat(let count):
            let isOne = isRevealed && count == 1
            return MarkStyle(
                color: isOne ? Theme.Color.accent : Theme.Color.textPrimary,
                heightFraction: isOne ? 0.42 : 0.34,
                width: 5,
                fontSize: 24,
                label: isRevealed ? count.map(String.init) : nil
            )
        case .subdivision(let slot):
            // The swung "a" is a step, drawn nearly as loud as a beat and
            // in the accent: it's the thing this count exists to teach.
            if slot == subdivision.stepSlot {
                return MarkStyle(
                    color: Theme.Color.accent,
                    heightFraction: 0.26,
                    width: 4,
                    fontSize: 20,
                    label: subdivision.syllable(at: slot)
                )
            }
            return MarkStyle(
                color: Theme.Color.textTertiary,
                heightFraction: 0.14,
                width: 2.5,
                fontSize: 13,
                label: labelsSubdivisions ? subdivision.syllable(at: slot) : nil
            )
        }
    }
}

/// One thing drawn on the count lane.
struct CountLaneMark: Equatable {
    enum Kind: Equatable {
        /// `count` is the 1-based position in the 8, nil before the
        /// downbeat is placed.
        case beat(count: Int?)
        case subdivision(slot: Int)
    }

    let time: Double
    let kind: Kind
}

/// The pure parts of the count lane, kept out of the view so they
/// can be tested without drawing anything.
enum CountLaneGeometry {

    /// Which count of the 8 beat `index` is, given that `anchorIndex` is a 1.
    static func count(ofBeat index: Int, anchorIndex: Int?, countLength: Int) -> Int? {
        guard let anchorIndex, countLength > 0 else { return nil }
        let offset = (index - anchorIndex) % countLength
        return (offset + countLength) % countLength + 1
    }

    /// The count being danced at `time`: that of the last beat to have
    /// landed, so the big number changes as its mark crosses the line and
    /// not half a beat before. Nil until the first beat.
    static func count(at time: Double, beatTimes: [Double], anchorIndex: Int?, countLength: Int) -> Int? {
        let landed = BeatLaneGeometry.visibleIndices(beatTimes: beatTimes, around: time, past: .infinity, future: 0)
        guard let current = landed.last else { return nil }
        return count(ofBeat: current, anchorIndex: anchorIndex, countLength: countLength)
    }

    /// Every beat and audible subdivision inside `window` (seconds). Silent
    /// slots are left out: a mark where no step goes would invite one.
    static func marks(
        beatTimes: [Double],
        in window: ClosedRange<Double>,
        subdivision: CountSubdivision,
        anchorIndex: Int?,
        countLength: Int,
        phrasing: CountPhrasing = .pairs
    ) -> [CountLaneMark] {
        let visible = BeatLaneGeometry.visibleIndices(
            beatTimes: beatTimes,
            around: window.lowerBound,
            past: 0,
            future: window.upperBound - window.lowerBound
        )
        // The beat just before the window can still have subdivisions on
        // screen after it has scrolled off itself.
        let first = max(0, visible.lowerBound - 1)

        var marks: [CountLaneMark] = []
        for index in first..<max(first, visible.upperBound) {
            let beat = beatTimes[index]
            if visible.contains(index) {
                let count = count(ofBeat: index, anchorIndex: anchorIndex, countLength: countLength)
                marks.append(CountLaneMark(time: beat, kind: .beat(count: count)))
            }
            guard index + 1 < beatTimes.count else { continue }
            let span = beatTimes[index + 1] - beat
            let beatsFromOne = anchorIndex.map { index - $0 }
            for slot in 1..<max(1, subdivision.perBeat)
            where subdivision.isAudible(slot: slot, beatsFromOne: beatsFromOne, phrasing: phrasing) {
                let slotTime = beat + span * Double(slot) / Double(subdivision.perBeat)
                guard window.contains(slotTime) else { continue }
                marks.append(CountLaneMark(time: slotTime, kind: .subdivision(slot: slot)))
            }
        }
        return marks
    }

    /// Seconds between adjacent subdivision slots around `time`, or 0
    /// where there's no beat interval to measure.
    static func slotSpacing(beatTimes: [Double], near time: Double, perBeat: Int) -> Double {
        guard perBeat > 0, beatTimes.count >= 2 else { return 0 }
        let next = beatTimes.firstIndex { $0 > time } ?? beatTimes.count - 1
        let index = max(1, next)
        return (beatTimes[index] - beatTimes[index - 1]) / Double(perBeat)
    }
}

// MARK: - Transport

/// Phrase-relative transport. The skip buttons move by musical structure
/// rather than by a fixed number of seconds, because "back one phrase" is
/// what a dancer actually wants and "back 15 seconds" never lands anywhere
/// useful.
struct PhraseTransport: View {
    let isPlaying: Bool
    let isEnabled: Bool
    let onPrevious: () -> Void
    let onTogglePlay: () -> Void
    let onNext: () -> Void

    var body: some View {
        HStack(spacing: 28) {
            TransportButton(
                systemName: "backward.end.fill",
                size: 22,
                isEnabled: isEnabled,
                action: onPrevious
            )
            .accessibilityLabel("Previous phrase")

            Button(action: onTogglePlay) {
                Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 26, weight: .bold))
                    .foregroundStyle(.black)
                    .frame(width: 62, height: 62)
                    .background(Theme.Color.accent, in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isPlaying ? "Pause" : "Play")

            TransportButton(
                systemName: "forward.end.fill",
                size: 22,
                isEnabled: isEnabled,
                action: onNext
            )
            .accessibilityLabel("Next phrase")
        }
    }
}

private struct TransportButton: View {
    let systemName: String
    let size: CGFloat
    let isEnabled: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(isEnabled ? Theme.Color.textPrimary : Theme.Color.textTertiary)
                .frame(width: 44, height: 44)
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
    }
}

// MARK: - Anchor correction

/// Always-present correction for the auto-placed downbeat.
///
/// The anchor is a guess and will sometimes sit off. Nudging is offered
/// permanently rather than behind a setup step, so a wrong count costs one
/// tap instead of a trip through a settings screen.
///
/// Three strides, because the guess can be wrong at three scales and each
/// is a different fix: a beat (the bar line is off), four beats (the bar is
/// right but "1" is really "5" — the 8-count is flipped) and eight beats
/// (the 8 is right but the phrase turns over on a different 8). Fixing an
/// off-by-four with single-beat arrows takes four taps and the knowledge
/// that four is what you need — exactly what someone still learning to
/// hear the count doesn't have.
struct AnchorNudgeBar: View {
    let hasAnchor: Bool
    let onShift: (Int) -> Void
    let onTapBeatOne: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            if hasAnchor {
                NudgePair(caption: "beat", unit: "one beat", step: 1, onShift: onShift)
                NudgePair(caption: "8-count", unit: "four beats", step: 4, onShift: onShift)
                NudgePair(caption: "phrase", unit: "one 8-count", step: 8, onShift: onShift)
            } else {
                Text("No count yet")
                    .font(Theme.Font.caption)
                    .foregroundStyle(Theme.Color.textTertiary)
            }
            Spacer()
            Button(action: onTapBeatOne) {
                Label("Tap on 1", systemImage: "hand.tap")
                    .font(.system(.caption, design: .rounded, weight: .semibold))
                    .foregroundStyle(Theme.Color.accent)
            }
            .buttonStyle(.plain)
        }
    }
}

/// Back/forward arrows for one nudge stride, captioned with what they move.
private struct NudgePair: View {
    let caption: String
    /// Spoken form of the stride, for the accessibility labels.
    let unit: String
    let step: Int
    let onShift: (Int) -> Void

    var body: some View {
        VStack(spacing: 3) {
            HStack(spacing: 2) {
                NudgeButton(systemName: "chevron.left") { onShift(-step) }
                    .accessibilityLabel("Shift beat 1 back \(unit)")
                NudgeButton(systemName: "chevron.right") { onShift(step) }
                    .accessibilityLabel("Shift beat 1 forward \(unit)")
            }
            Text(caption)
                .font(.system(size: 9, weight: .medium, design: .rounded))
                .foregroundStyle(Theme.Color.textTertiary)
        }
    }
}

private struct NudgeButton: View {
    let systemName: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(Theme.Color.textPrimary)
                .frame(width: 28, height: 24)
                .background(Theme.Color.surfaceElevated, in: RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Overflow menu

/// The player's ⋯ menu. Re-detection lives here rather than on the face of
/// the player: it is a repair, not a control, and the anchor nudges already
/// cover the everyday case. Disabled while an analysis is running so two
/// can't race for the same clip.
struct ListeningMoreMenu: View {
    let isAnalyzing: Bool
    let onRedetect: () -> Void

    var body: some View {
        Menu {
            Button(action: onRedetect) {
                Label("Re-detect beats", systemImage: "waveform.badge.magnifyingglass")
            }
            .disabled(isAnalyzing)
        } label: {
            Image(systemName: "ellipsis.circle")
        }
        .accessibilityLabel("More")
    }
}

// MARK: - Toggles

struct PlayerToggleChip: View {
    let title: String
    let systemImage: String
    let isOn: Bool
    let isEnabled: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .font(.system(.caption, design: .rounded, weight: .semibold))
                .foregroundStyle(foreground)
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(isOn ? Theme.Color.accent : Theme.Color.surfaceElevated, in: Capsule())
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
    }

    private var foreground: Color {
        if !isEnabled { return Theme.Color.textTertiary }
        return isOn ? .black : Theme.Color.textSecondary
    }
}

// MARK: - Analysis banner

/// Shown while the beat grid is still being computed. Playback is never
/// blocked on analysis, so this reports progress rather than gating.
struct AnalyzingBanner: View {
    var body: some View {
        HStack(spacing: 8) {
            ProgressView().tint(Theme.Color.accent)
            Text("Finding the beat…")
                .font(Theme.Font.caption)
                .foregroundStyle(Theme.Color.textSecondary)
        }
    }
}

// MARK: - Around the counter

/// The row above the count: the tempo, once known, or that it's being
/// worked out.
struct CounterHeader: View {
    let bpm: Double?
    let isAnalyzing: Bool

    var body: some View {
        HStack(spacing: 8) {
            if let bpm, bpm > 0 {
                Text("\(Int(bpm.rounded())) BPM")
                    .font(.system(.footnote, design: .rounded, weight: .bold))
                    .foregroundStyle(Theme.Color.accent)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Theme.Color.accentSoft, in: Capsule())
            }
            if isAnalyzing {
                AnalyzingBanner()
            }
            Spacer()
        }
        // Pinned: this row is empty before analysis lands and gains a chip
        // afterwards, which would otherwise jog the whole screen down the
        // moment the beat grid arrives.
        .frame(height: 30)
    }
}

/// Where the playhead is and how long the clip runs, under the scrubber.
struct ScrubberTimes: View {
    let position: Double
    let duration: Double

    var body: some View {
        HStack {
            Text(LibraryFormatter.position(position))
            Spacer()
            Text(LibraryFormatter.duration(duration))
        }
        .font(Theme.Font.timestamp)
        .foregroundStyle(Theme.Color.textTertiary)
    }
}

// MARK: - Subdivision picker

/// Chooses how finely the count is spoken and clicked.
struct SubdivisionMenu: View {
    let selection: CountSubdivision
    var phrasing: CountPhrasing = .pairs
    let onSelect: (CountSubdivision) -> Void

    var body: some View {
        Menu {
            Picker("Count", selection: binding) {
                ForEach(CountSubdivision.allCases) { option in
                    Text(option.label(phrasing)).tag(option)
                }
            }
        } label: {
            HStack(spacing: 4) {
                Text(selection.label(phrasing))
                    .font(.system(.caption, design: .rounded, weight: .semibold))
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 8, weight: .bold))
            }
            .foregroundStyle(Theme.Color.textSecondary)
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(Theme.Color.surfaceElevated, in: Capsule())
        }
    }

    private var binding: Binding<CountSubdivision> {
        Binding(get: { selection }, set: onSelect)
    }
}
