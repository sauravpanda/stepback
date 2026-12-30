import SwiftUI

// MARK: - Coach feedback

extension PracticeView {
    /// The coach's notes take the controls' place while open, so the video
    /// keeps its height; the transport stays under them.
    @ViewBuilder
    var controlsOrCoach: some View {
        if coachPanelOpen, let report = coachFeedback.report(for: clip) {
            VStack(spacing: 10) {
                CoachPanel(
                    vm: vm,
                    report: report,
                    moments: CoachFeedbackMatcher.moments(of: report, on: clip.coachTimeline),
                    timeline: clip.coachTimeline,
                    chanceRate: coachFeedback.file?.chanceRate,
                    onClose: { coachPanelOpen = false }
                )
                PracticeScrubber(vm: vm, beatTimes: [], downbeatIndices: [])
                transportRow
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        } else {
            controls
        }
    }
}
