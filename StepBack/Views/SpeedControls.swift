import SwiftUI

// MARK: - Speed pills

/// Preset speeds with a slider beneath for everything in between.
struct SpeedPills: View {
    static let speeds: [Double] = [0.25, 0.5, 0.75, 1.0, 1.25, 1.5]
    let selected: Double
    let onSelect: (Double) -> Void

    var body: some View {
        VStack(spacing: 14) {
            HStack(spacing: 4) {
                ForEach(Self.speeds, id: \.self, content: pill)
            }
            HStack(spacing: 10) {
                nudgeButton("minus", label: "Slower", by: -1)
                Slider(value: notch, in: SpeedScale.notches, step: 1)
                    .tint(tint)
                    .accessibilityLabel("Practice speed")
                    .accessibilityValue(SpeedFormatter.precise(selected))
                nudgeButton("plus", label: "Faster", by: 1)
                Text(SpeedFormatter.precise(selected))
                    .font(.system(.callout, design: .rounded, weight: .bold))
                    .monospacedDigit()
                    .foregroundStyle(tint)
                    .fixedSize()
                    .accessibilityHidden(true)
            }
        }
    }

    private var tint: Color { Theme.Color.speedPillColor(for: selected) }

    /// The slider moves in whole notches; see `SpeedScale`.
    private var notch: Binding<Double> {
        Binding(
            get: { SpeedScale.notch(for: selected) },
            set: { select(SpeedScale.speed(atNotch: $0)) }
        )
    }

    private func select(_ speed: Double) {
        if speed != selected { onSelect(speed) }
    }

    private func pill(_ speed: Double) -> some View {
        let isSelected = SpeedFormatter.equals(selected, speed)
        let tint = Theme.Color.speedPillColor(for: speed)
        return Button {
            onSelect(speed)
        } label: {
            Text(SpeedFormatter.pill(speed))
                .font(.system(.footnote, design: .rounded, weight: .semibold))
                .lineLimit(1)
                .fixedSize()
                .foregroundStyle(isSelected ? .black : tint)
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .background(
                    Capsule()
                        .fill(isSelected ? tint : Theme.Color.surfaceElevated)
                )
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func nudgeButton(_ systemName: String, label: String, by count: Int) -> some View {
        Button {
            select(SpeedScale.nudge(selected, by: count))
        } label: {
            Image(systemName: systemName)
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(Theme.Color.textPrimary)
                .frame(width: 32, height: 32)
                .background(Theme.Color.surfaceElevated, in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

// MARK: - Speed button (compact form for the transport row)

/// The current speed as a tinted capsule; tapping opens `SpeedPills` in a
/// popover. A popover rather than a Menu because a Menu can't hold a slider,
/// and rather than a sheet so the video stays visible while the speed is
/// adjusted against it.
struct SpeedMenuButton: View {
    let selected: Double
    let onSelect: (Double) -> Void

    @State private var isPresented = false

    var body: some View {
        Button {
            isPresented = true
        } label: {
            HStack(spacing: 4) {
                Text(SpeedFormatter.precise(selected))
                    .font(.system(.footnote, design: .rounded, weight: .bold))
                    .monospacedDigit()
                    .lineLimit(1)
                    .foregroundStyle(.black)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.black.opacity(0.7))
            }
            .fixedSize()
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Capsule().fill(Theme.Color.speedPillColor(for: selected)))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Practice speed: \(SpeedFormatter.precise(selected))")
        // Arrow on the popover's bottom edge, so it opens above the button
        // and leaves the transport row clear.
        .popover(isPresented: $isPresented, attachmentAnchor: .point(.top), arrowEdge: .bottom) {
            SpeedPills(selected: selected, onSelect: onSelect)
                .padding(16)
                .frame(idealWidth: 340)
                .presentationCompactAdaptation(.popover)
                .presentationBackground(Theme.Color.surface)
                .preferredColorScheme(.dark)
        }
    }
}
