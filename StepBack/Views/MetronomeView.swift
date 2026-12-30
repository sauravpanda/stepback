import SwiftUI

/// The Metronome tab: a count with no song under it.
///
/// For drilling a rhythm before taking it to music — the swung triple
/// above all, whose late "a" is far easier to find against a bare click
/// than inside a full mix. It opens on that count for the same reason.
/// The display is the Listen tab's: the big number for the beat, the lane
/// for what's coming.
struct MetronomeView: View {

    /// Tempos WCS is commonly danced at, so the slider rarely needs a drag.
    static let presets: [(name: String, bpm: Double)] = [
        ("Slow", 85), ("Social", 100), ("Fast", 120)
    ]

    @AppStorage(SettingsKeys.metronomeBPM) private var bpm: Double = 100
    @AppStorage(SettingsKeys.metronomeSubdivision) private var subdivisionRaw = CountSubdivision.swung.rawValue
    @StateObject private var engine = MetronomeEngine()

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 22) {
                    countBlock
                    tempoBlock
                    HStack {
                        SubdivisionMenu(selection: subdivision, phrasing: MetronomeLoop.phrasing) { picked in
                            subdivisionRaw = picked.rawValue
                            restartIfPlaying()
                        }
                        Spacer()
                    }
                    playButton
                    if engine.startFailed {
                        Text("Couldn't start the sound. Another app may be using it — try again in a moment.")
                            .font(Theme.Font.caption)
                            .foregroundStyle(Color(hex: 0xFF5F5F))
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    hint
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .background(Theme.Color.background.ignoresSafeArea())
            .navigationTitle("Metronome")
            .toolbarBackground(Theme.Color.background, for: .navigationBar)
            .toolbarColorScheme(.dark, for: .navigationBar)
        }
        // Switching tabs shouldn't leave a click running under the Listen
        // tab's music. Locking the phone doesn't come through here, so the
        // click carries on, as the app's other players do.
        .onDisappear { engine.stop() }
        .keepScreenAwake(while: engine.isPlaying)
    }

    private var subdivision: CountSubdivision {
        CountSubdivision(rawValue: subdivisionRaw) ?? .swung
    }

    // MARK: - Sections

    /// Redrawn from the audio clock at display rate, like the Listen
    /// counter, so the lane moves smoothly and crosses the line on the
    /// click rather than up to a frame either side of it.
    private var countBlock: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !engine.isPlaying)) { _ in
            let elapsed = engine.elapsed ?? 0
            let period = engine.isPlaying ? engine.beatPeriod : 60 / bpm
            let beatIndex = MetronomeLoop.beatIndex(at: elapsed, period: period)
            let lane = MetronomeLoop.beats(
                around: elapsed,
                period: period,
                window: -CountLane.past...CountLane.future,
                countLength: PhraseAnchor.countLength
            )
            VStack(spacing: 10) {
                PhraseCounter(
                    position: engine.isPlaying ? beatIndex % PhraseAnchor.countLength + 1 : nil,
                    phraseLength: PhraseAnchor.countLength,
                    isRevealed: true,
                    pulseID: beatIndex
                )
                CountLane(
                    beatTimes: lane.times,
                    anchorIndex: lane.anchorIndex,
                    countLength: PhraseAnchor.countLength,
                    subdivision: subdivision,
                    isRevealed: true,
                    time: elapsed,
                    phrasing: MetronomeLoop.phrasing
                )
            }
        }
    }

    private var tempoBlock: some View {
        VStack(spacing: 12) {
            HStack(spacing: 18) {
                tempoStep(by: -1, systemImage: "minus")
                VStack(spacing: 0) {
                    Text("\(Int(bpm))")
                        .font(.system(size: 44, weight: .black, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(Theme.Color.textPrimary)
                    Text("BPM")
                        .font(Theme.Font.caption)
                        .foregroundStyle(Theme.Color.textTertiary)
                }
                .frame(minWidth: 96)
                tempoStep(by: 1, systemImage: "plus")
            }
            // Restarting re-renders the loop, so it waits for the drag to
            // end rather than stuttering through every value on the way.
            Slider(value: $bpm, in: MetronomeEngine.tempoRange, step: 1) { editing in
                if !editing { restartIfPlaying() }
            }
            .tint(Theme.Color.accent)
            .accessibilityLabel("Tempo")
            .accessibilityValue("\(Int(bpm)) beats per minute")
            HStack(spacing: 8) {
                ForEach(Self.presets, id: \.name) { preset in
                    PlayerToggleChip(
                        title: "\(preset.name) \(Int(preset.bpm))",
                        systemImage: "speedometer",
                        isOn: Int(bpm) == Int(preset.bpm),
                        isEnabled: true
                    ) {
                        setTempo(preset.bpm)
                    }
                }
                Spacer()
            }
        }
        .padding(14)
        .background(Theme.Color.surface, in: RoundedRectangle(cornerRadius: Theme.Metrics.cornerRadius))
    }

    private func tempoStep(by delta: Double, systemImage: String) -> some View {
        Button {
            setTempo(bpm + delta)
        } label: {
            Image(systemName: systemImage)
                .font(.system(size: 18, weight: .bold))
                .foregroundStyle(Theme.Color.textPrimary)
                .frame(width: 48, height: 48)
                .background(Theme.Color.surfaceElevated, in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(delta > 0 ? "Faster" : "Slower")
    }

    private var playButton: some View {
        Button {
            if engine.isPlaying {
                engine.stop()
            } else {
                engine.start(bpm: bpm, subdivision: subdivision)
            }
        } label: {
            Label(engine.isPlaying ? "Stop" : "Start", systemImage: engine.isPlaying ? "stop.fill" : "play.fill")
                .font(.system(.title3, design: .rounded, weight: .bold))
                .foregroundStyle(.black)
                // Fading one word into the other goes through the shader
                // compiler, just as the first click is due; see `EnergyStrip`.
                .transaction { $0.animation = nil }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 16)
                .background(Theme.Color.accent, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private var hintText: String? {
        switch subdivision {
        case .swung:
            "Count in twos: 1 & a 2, 3 & a 4. Step on every number and on the pink \"a\" — the \"&\" stays silent. Keep the \"a\" late, close to the next number."
        case .pairedEighth:
            "Count in twos: 1 & 2, 3 & 4. Step on every number and on the pink \"&\", exactly halfway between them. Nothing falls between 2 and 3."
        case .quarter, .eighth, .triplet, .sixteenth:
            nil
        }
    }

    @ViewBuilder
    private var hint: some View {
        if let hintText {
            Text(hintText)
                .font(Theme.Font.caption)
                .foregroundStyle(Theme.Color.textTertiary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: - Actions

    private func setTempo(_ value: Double) {
        bpm = min(MetronomeEngine.tempoRange.upperBound, max(MetronomeEngine.tempoRange.lowerBound, value.rounded()))
        restartIfPlaying()
    }

    /// A change of tempo or count re-renders the loop, which starts it
    /// again from 1 — the only clean place to pick up a new grid.
    private func restartIfPlaying() {
        guard engine.isPlaying else { return }
        engine.start(bpm: bpm, subdivision: subdivision)
    }
}

#Preview {
    MetronomeView()
}
