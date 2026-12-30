import SwiftData
import SwiftUI

/// The Coach tab: every video with feedback, by event, newest first.
/// Tapping one opens it in the player with the coach's notes already up.
struct CoachView: View {

    @ObservedObject private var store = CoachFeedbackStore.shared
    @Query private var clips: [DanceClip]
    @State private var openedClip: DanceClip?

    var body: some View {
        NavigationStack {
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Theme.Color.background.ignoresSafeArea())
                .navigationTitle("Coach")
                .toolbarBackground(Theme.Color.background, for: .navigationBar)
                .toolbarColorScheme(.dark, for: .navigationBar)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        NavigationLink {
                            CoachFeedbackView()
                        } label: {
                            Label("Feedback file and videos", systemImage: "square.and.arrow.down")
                        }
                    }
                }
                .navigationDestination(
                    isPresented: Binding(
                        get: { openedClip != nil },
                        set: { if !$0 { openedClip = nil } }
                    )
                ) {
                    PushedScreen {
                        if let clip = openedClip {
                            PracticeView(clip: clip, showsCoachNotes: true)
                        }
                    }
                }
        }
    }

    @ViewBuilder
    private var content: some View {
        if store.reports.isEmpty {
            ContentUnavailableView {
                Label("No feedback yet", systemImage: "text.bubble")
            } description: {
                Text("Bring in the file wcs-analyzer exports to see its notes on your videos.")
            } actions: {
                NavigationLink("Import Feedback") { CoachFeedbackView() }
                    .buttonStyle(.borderedProminent)
            }
        } else {
            list
        }
    }

    private var list: some View {
        let clipsByReport = Dictionary(
            clips.compactMap { clip in store.report(for: clip).map { ($0.id, clip) } }
        ) { first, _ in first }
        return List {
            ForEach(CoachEvent.events(in: store.reports)) { event in
                Section(event.name) {
                    ForEach(event.reports) { report in
                        row(report, clip: clipsByReport[report.id])
                    }
                }
                .listRowBackground(Theme.Color.surface)
            }
        }
        .scrollContentBackground(.hidden)
    }

    private func row(_ report: CoachReport, clip: DanceClip?) -> some View {
        Button { openedClip = clip } label: {
            CoachReportRow(report: report, clip: clip)
        }
        .buttonStyle(.plain)
        .disabled(clip == nil)
    }
}

/// The reports from one event, in the order they were danced.
struct CoachEvent: Identifiable, Equatable {
    let name: String
    let reports: [CoachReport]

    var id: String { name }

    /// Newest event first.
    static func events(in reports: [CoachReport]) -> [CoachEvent] {
        func recorded(_ report: CoachReport) -> Double { report.recordedAt.first ?? 0 }
        return Dictionary(grouping: reports) { $0.titleParts.event }
            .map { CoachEvent(name: $0.key, reports: $0.value.sorted { recorded($0) < recorded($1) }) }
            .sorted { recorded($0.reports[0]) > recorded($1.reports[0]) }
    }
}

extension CoachReport {
    /// "Semi song 2 · The Open 2026" as its song and its event. A title
    /// without an event is its own event.
    var titleParts: (song: String, event: String) {
        guard let separator = title.range(of: " · ") else { return (title, title) }
        return (String(title[..<separator.lowerBound]), String(title[separator.upperBound...]))
    }
}

private struct CoachReportRow: View {
    let report: CoachReport
    /// Nil when the video isn't in StepBack.
    let clip: DanceClip?

    var body: some View {
        HStack(spacing: 12) {
            thumbnail
                .frame(width: 56, height: 56)
                .clipShape(RoundedRectangle(cornerRadius: 10))
            VStack(alignment: .leading, spacing: 3) {
                Text(report.titleParts.song)
                    .font(.system(.body, design: .rounded, weight: .semibold))
                    .foregroundStyle(Theme.Color.textPrimary)
                if let result = report.result {
                    Text(result)
                        .font(Theme.Font.caption)
                        .foregroundStyle(Theme.Color.textSecondary)
                        .lineLimit(2)
                }
                Text(clip == nil ? "Video not in StepBack" : counts)
                    .font(Theme.Font.caption)
                    .foregroundStyle(Theme.Color.textTertiary)
            }
            Spacer(minLength: 0)
            if clip != nil {
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.Color.textTertiary)
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private var counts: String {
        var parts = [
            "\(report.moments.filter { $0.kind == .refine }.count) to work on",
            "\(report.moments.filter { $0.kind == .keep }.count) working"
        ]
        if let score = report.song?.phraseScore, score.seen > 0 {
            parts.append("\(score.marked)/\(score.seen) phrases")
        }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder
    private var thumbnail: some View {
        if let clip {
            ClipThumbnail(clip: clip) { Theme.Color.surfaceElevated }
        } else {
            Theme.Color.surfaceElevated
                .overlay(Image(systemName: "video.slash").foregroundStyle(Theme.Color.textTertiary))
        }
    }
}
