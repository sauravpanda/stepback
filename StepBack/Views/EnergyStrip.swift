import SwiftUI

/// The music's shape, drawn behind the scrubber: bar height is loudness,
/// and bars light up where the sound changes — which is where phrases tend
/// to turn over. It knows nothing about the beat grid, so phrase marks that
/// sit on lit bars are independent evidence that the grid is right.
///
/// Drawn with shapes rather than a `Canvas` on purpose. The first `Canvas`
/// in the app compiles a Metal shader on the main thread; on a busy machine
/// that wait was measured at 8 and 130 seconds, with the player frozen.
struct EnergyStrip: View {
    let profile: EnergyProfile
    /// The length of the timeline the strip sits behind.
    let duration: Double

    private static let barPitch: CGFloat = 4

    var body: some View {
        GeometryReader { proxy in
            let bars = profile.bars(Int(proxy.size.width / Self.barPitch), duration: duration)
            ZStack {
                EnergyBars(bars: bars)
                    .fill(Theme.Color.textTertiary.opacity(0.45))
                ForEach(1...EnergyProfile.Bar.changeLevels, id: \.self) { level in
                    EnergyBars(bars: bars, changeLevel: level)
                        .fill(Theme.Color.speedCyan.opacity(
                            Double(level) / Double(EnergyProfile.Bar.changeLevels)
                        ))
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Every bar as one path, or only those at one level of change, so the
/// whole strip is a handful of layers however wide it is.
private struct EnergyBars: Shape {
    let bars: [EnergyProfile.Bar]
    var changeLevel: Int?

    private static let barWidth: CGFloat = 2.5

    func path(in rect: CGRect) -> Path {
        let pitch = rect.width / CGFloat(max(1, bars.count))
        return Path { path in
            for (index, bar) in bars.enumerated() where changeLevel == nil || bar.changeLevel == changeLevel {
                let height = max(3, rect.height * CGFloat(0.15 + 0.85 * bar.energy))
                path.addRoundedRect(
                    in: CGRect(
                        x: rect.minX + CGFloat(index) * pitch + (pitch - Self.barWidth) / 2,
                        y: rect.midY - height / 2,
                        width: Self.barWidth,
                        height: height
                    ),
                    cornerSize: CGSize(width: Self.barWidth / 2, height: Self.barWidth / 2)
                )
            }
        }
    }
}
