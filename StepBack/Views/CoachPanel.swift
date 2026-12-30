import SwiftUI

extension CoachMoment.Kind {
    var label: String {
        switch self {
        case .refine: "Work on"
        case .keep: "Working"
        case .question: "Check"
        }
    }

    var systemImage: String {
        switch self {
        case .refine: "wrench.and.screwdriver.fill"
        case .keep: "checkmark.circle.fill"
        case .question: "questionmark.circle.fill"
        }
    }

    var tint: Color {
        switch self {
        case .refine: Theme.Color.speedOrange
        case .keep: Theme.Color.speedGreen
        case .question: Theme.Color.speedCyan
        }
    }
}

/// Opens the panel. Only on clips the coach has written about.
struct CoachBar: View {
    let moments: [CoachMoment]
    let onOpen: () -> Void

    var body: some View {
        Button(action: onOpen) {
            HStack(spacing: 8) {
                Text("Coach notes")
                    .font(.system(.footnote, design: .rounded, weight: .bold))
                    .foregroundStyle(Theme.Color.textPrimary)
                ForEach([CoachMoment.Kind.refine, .keep, .question], id: \.self) { kind in
                    let count = moments.filter { $0.kind == kind }.count
                    if count > 0 {
                        Label("\(count)", systemImage: kind.systemImage)
                            .font(.system(.caption, design: .rounded, weight: .semibold))
                            .foregroundStyle(kind.tint)
                            .accessibilityLabel("\(count) \(kind.label)")
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(Theme.Color.textTertiary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(Theme.Color.surfaceElevated, in: RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
    }
}

/// The coach's notes under the video. Tapping one loops that stretch.
struct CoachPanel: View {
    private enum Page: Hashable { case moments, song, overview }

    @ObservedObject var vm: PracticePlayerViewModel
    let report: CoachReport
    /// The report's moments, already on this clip's timeline.
    let moments: [CoachMoment]
    let timeline: CoachFeedbackMatcher.Timeline
    let chanceRate: Double?
    let onClose: () -> Void

    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @State private var page: Page = .moments
    @State private var filter: CoachMoment.Kind?
    @State private var activeID: String?
    /// Start of the loop this panel last set, so closing clears that loop
    /// but never one the user placed with A and B.
    @State private var ownLoopStart: Double?
    /// The phrase change being looped, for stepping to the one beside it.
    @State private var activePhrase: Double?

    private var shown: [CoachMoment] {
        moments.filter { filter == nil || $0.kind == filter }
    }

    var body: some View {
        VStack(spacing: 8) {
            header
            switch page {
            case .moments:
                filterRow
                momentList
            case .song:
                songPage
            case .overview:
                overview
            }
        }
        .frame(height: verticalSizeClass == .compact ? 150 : 300)
        .onChange(of: vm.loopStart) { _, _ in
            // Clearing or moving the loop by hand leaves the moment.
            if let active = moments.first(where: { $0.id == activeID }),
               vm.loopStart != active.loopRange(clipDuration: vm.duration).lowerBound {
                activeID = nil
            }
        }
    }

    private var header: some View {
        HStack(spacing: 2) {
            Picker("Page", selection: $page) {
                Text("Moments").tag(Page.moments)
                if report.song != nil {
                    Text("Song").tag(Page.song)
                }
                Text("Overview").tag(Page.overview)
            }
            .pickerStyle(.segmented)
            headerButton("chevron.up", label: page == .song ? "Previous phrase change" : "Previous moment") { step(-1) }
            headerButton("chevron.down", label: page == .song ? "Next phrase change" : "Next moment") { step(1) }
            headerButton("xmark.circle.fill", label: "Close coach notes") {
                if let ownLoopStart, vm.loopStart == ownLoopStart { vm.clearLoop() }
                onClose()
            }
        }
    }

    private func headerButton(_ image: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: image)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Theme.Color.textSecondary)
                .frame(width: 40, height: 36)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private var filterRow: some View {
        HStack(spacing: 6) {
            filterChip(nil, title: "All")
            ForEach([CoachMoment.Kind.refine, .keep, .question], id: \.self) { kind in
                if moments.contains(where: { $0.kind == kind }) {
                    filterChip(kind, title: kind.label)
                }
            }
            Spacer(minLength: 0)
        }
    }

    private func filterChip(_ kind: CoachMoment.Kind?, title: String) -> some View {
        let isOn = filter == kind
        return Button { filter = kind } label: {
            Text(title)
                .font(.system(.caption, design: .rounded, weight: .semibold))
                .foregroundStyle(isOn ? .black : Theme.Color.textSecondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(isOn ? (kind?.tint ?? .white) : Theme.Color.surfaceElevated, in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private var momentList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 8) {
                    if let caution = report.caution {
                        Label("Take these with care: \(caution)", systemImage: "exclamationmark.triangle")
                            .font(Theme.Font.caption)
                            .foregroundStyle(Theme.Color.speedOrange)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    ForEach(shown) { moment in
                        CoachMomentRow(
                            moment: moment,
                            isActive: moment.id == activeID,
                            onPlay: { play(moment) },
                            onStep: { time in
                                vm.pause()
                                vm.seek(to: time)
                            }
                        )
                            .id(moment.id)
                    }
                }
            }
            .onChange(of: activeID) { _, id in
                guard let id else { return }
                withAnimation { proxy.scrollTo(id, anchor: .top) }
            }
        }
    }

    @ViewBuilder
    private var songPage: some View {
        if let song = report.song {
            CoachSongPage(
                song: song.shifted(onto: timeline),
                chanceRate: chanceRate,
                currentTime: vm.currentTime,
                duration: vm.duration,
                onSeek: vm.seek(to:),
                onPlay: playPhrase
            )
        }
    }

    private var overview: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let result = report.result {
                    Text(result)
                        .font(Theme.Font.bodyEmphasized)
                        .foregroundStyle(Theme.Color.textPrimary)
                }
                section("In short", report.summary)
                section("Work on first", report.workOn)
                ForEach(Array(report.themes.enumerated()), id: \.offset) { _, theme in
                    VStack(alignment: .leading, spacing: 6) {
                        section(theme.title, theme.detail)
                        exampleChips(CoachFeedbackMatcher.shift(theme.examples, onto: timeline))
                    }
                }
                if !report.doingWell.isEmpty {
                    section("Doing well", report.doingWell.joined(separator: "\n\n"))
                }
                CoachAnalysis(report: report)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func section(_ title: String, _ text: String) -> some View {
        CoachSection(title: title, text: text)
    }

    private func exampleChips(_ times: [Double]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(times, id: \.self) { time in
                    Button {
                        playExample(time)
                    } label: {
                        Label(LibraryFormatter.position(time), systemImage: "play.fill")
                            .font(Theme.Font.timestamp)
                            .foregroundStyle(Theme.Color.accent)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Theme.Color.accentSoft, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    // MARK: - Playback

    private func play(_ moment: CoachMoment) {
        activeID = moment.id
        activePhrase = nil
        loop(moment.loopRange(clipDuration: vm.duration))
    }

    private func playExample(_ time: Double) {
        activeID = nil
        activePhrase = nil
        loop(CoachMoment.loopRange(from: time, to: time + 4, clipDuration: vm.duration))
    }

    private func playPhrase(_ time: Double) {
        playExample(time)
        activePhrase = time
    }

    private func loop(_ range: ClosedRange<Double>) {
        ownLoopStart = range.lowerBound
        vm.setLoop(start: range.lowerBound, end: range.upperBound)
        vm.seek(to: range.lowerBound)
        vm.play()
    }

    /// Next or previous moment, or phrase change on the Song page.
    private func step(_ offset: Int) {
        if page == .song, let song = report.song?.shifted(onto: timeline) {
            let times = song.phrases.map(\.time)
            let active = vm.loopStart == ownLoopStart ? times.firstIndex { $0 == activePhrase } : nil
            if let target = stepTarget(offset, in: times, active: active) { playPhrase(times[target]) }
        } else {
            page = .moments
            let list = shown
            let active = list.firstIndex { $0.id == activeID }
            if let target = stepTarget(offset, in: list.map(\.start), active: active) { play(list[target]) }
        }
    }

    /// From the active entry, or from the playhead when none is active.
    private func stepTarget(_ offset: Int, in starts: [Double], active: Int?) -> Int? {
        let target: Int
        if let active {
            target = active + offset
        } else if offset > 0 {
            target = starts.firstIndex { $0 >= vm.currentTime } ?? starts.count - 1
        } else {
            target = starts.lastIndex { $0 < vm.currentTime } ?? 0
        }
        return starts.indices.contains(target) ? target : nil
    }
}
