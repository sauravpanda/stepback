import SwiftUI

/// Says how far to trust the detected "1", and what to do about it.
///
/// The person reading this is learning to hear beats and cannot check the
/// grid by ear, so the advice only ever asks for something they can see.
/// Re-detecting is offered for an unscored clip alone: the detector gives
/// the same answer every time, so on an unsure one it would change nothing.
struct PhraseConfidenceBadge: View {
    let confidence: PhraseConfidence
    let onRedetect: () -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Label(confidence.title, systemImage: confidence.symbol)
                .font(.system(.caption, design: .rounded, weight: .bold))
                .foregroundStyle(confidence.tint)
                .fixedSize()
            Text(confidence.advice)
                .font(Theme.Font.caption)
                .foregroundStyle(Theme.Color.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            if confidence == .notChecked {
                Button("Re-detect", action: onRedetect)
                    .font(.system(.caption, design: .rounded, weight: .semibold))
                    .foregroundStyle(Theme.Color.accent)
                    .buttonStyle(.plain)
                    .fixedSize()
            }
        }
        .accessibilityElement(children: .contain)
    }
}

extension PhraseConfidence {

    var title: String {
        switch self {
        case .sure: "Sure"
        case .fairlySure: "Fairly sure"
        case .unsure: "Unsure"
        case .notChecked: "Not checked"
        }
    }

    var advice: String {
        switch self {
        case .sure:
            "The 1 and the phrase start look right."
        case .fairlySure:
            "The 1 and the phrase start are probably right. Tall pink marks should sit on blue bars."
        case .unsure:
            "The 1 may be wrong. Use the phrase arrows to move the tall pink marks onto blue bars."
        case .notChecked:
            "This 1 has no score. Re-detect gives it one, but replaces a 1 you set yourself."
        }
    }

    var symbol: String {
        switch self {
        case .sure: "checkmark.circle.fill"
        case .fairlySure: "circle.lefthalf.filled"
        case .unsure: "questionmark.circle.fill"
        case .notChecked: "circle.dashed"
        }
    }

    var tint: Color {
        switch self {
        case .sure: Theme.Color.speedGreen
        case .fairlySure: Theme.Color.speedCyan
        case .unsure: Theme.Color.speedOrange
        case .notChecked: Theme.Color.textTertiary
        }
    }
}
