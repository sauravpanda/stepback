import SwiftUI

/// Move and Delete for the selected clips. Clips the search has hidden stay
/// selected but are left out of both, and the bar says so.
struct LibraryBulkActionBar: View {
    /// How many clips Move and Delete will act on.
    let count: Int
    /// How many more are selected but hidden by the search.
    let hiddenCount: Int
    let onMove: () -> Void
    let onDelete: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("\(count) selected")
                    .font(Theme.Font.bodyEmphasized)
                    .foregroundStyle(Theme.Color.textPrimary)
                if hiddenCount > 0 {
                    Text("\(hiddenCount) more hidden by search")
                        .font(Theme.Font.caption)
                        .foregroundStyle(Theme.Color.textSecondary)
                }
            }
            Spacer()
            Button(action: onMove) {
                Label("Move", systemImage: "folder")
                    .font(Theme.Font.bodyEmphasized)
                    .foregroundStyle(Theme.Color.accent)
            }
            .disabled(count < 1)
            Button(role: .destructive, action: onDelete) {
                Label("Delete", systemImage: "trash")
                    .font(Theme.Font.bodyEmphasized)
                    .foregroundStyle(.red)
            }
            .disabled(count < 1)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(
            Theme.Color.surfaceElevated
                .overlay(Rectangle().frame(height: 1).foregroundStyle(Theme.Color.divider), alignment: .top)
        )
    }
}

/// What a pending delete covers, fixed when Delete is tapped.
enum DeleteConfirmation: Identifiable {
    case single(DanceClip)
    case bulk([DanceClip])

    var id: String {
        switch self {
        case .single(let clip): "single-\(clip.id)"
        case .bulk(let clips): "bulk-" + clips.map(\.id.uuidString).joined(separator: ",")
        }
    }

    var title: String {
        switch self {
        case .single: "Delete this clip?"
        case .bulk(let clips): "Delete \(clips.count) clip\(clips.count == 1 ? "" : "s")?"
        }
    }

    var message: String {
        let clips: [DanceClip] = switch self {
        case .single(let clip): [clip]
        case .bulk(let clips): clips
        }
        return clips.contains(where: \.existsOnlyInApp)
            ? "Videos copied from your computer are deleted for good. Any others stay in Photos."
            : "The video itself stays in Photos — only StepBack's reference to it is removed."
    }
}
