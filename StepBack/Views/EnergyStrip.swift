import SwiftUI

/// The backdrop behind the Listen scrubber: bar height is loudness, and a
/// bar lights up where the sound changes. Phrase marks drawn on top should
/// sit on lit bars when the grid is right.
struct EnergyStrip: View {
    let profile: EnergyProfile
    /// The length of the timeline the strip sits behind.
    let duration: Double

    private static let barPitch: CGFloat = 4
    private static let barWidth: CGFloat = 2.5

    var body: some View {
        Canvas { context, size in
            let bars = profile.bars(Int(size.width / Self.barPitch), duration: duration)
            let pitch = size.width / CGFloat(max(1, bars.count))
            for (index, bar) in bars.enumerated() {
                let height = max(3, size.height * CGFloat(0.15 + 0.85 * bar.energy))
                let rect = CGRect(
                    x: CGFloat(index) * pitch + (pitch - Self.barWidth) / 2,
                    y: (size.height - height) / 2,
                    width: Self.barWidth,
                    height: height
                )
                let path = Path(roundedRect: rect, cornerRadius: Self.barWidth / 2)
                context.fill(path, with: .color(Theme.Color.textTertiary.opacity(0.45)))
                if bar.change > 0 {
                    context.fill(path, with: .color(Theme.Color.speedCyan.opacity(Double(bar.change))))
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
