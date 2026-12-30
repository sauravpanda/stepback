import SwiftUI

/// The song map: loudness, 8-counts and phrase changes, coloured by whether
/// the dancing marked them. Tap or drag to move through the video.
///
/// Shapes rather than a `Canvas`, for the reason given on `EnergyStrip`.
struct CoachSongMap: View {
    let song: CoachSong
    let currentTime: Double
    let duration: Double
    let onSeek: (Double) -> Void

    var body: some View {
        GeometryReader { geo in
            let width = max(1, geo.size.width)
            let scale = duration > 0 ? width / duration : 0
            ZStack(alignment: .topLeading) {
                LoudnessShape(beats: song.beats, energy: song.energy, duration: duration)
                    .fill(Theme.Color.speedCyan.opacity(0.28))
                    .padding(.top, 14)
                TickShape(times: song.eights, duration: duration)
                    .fill(Theme.Color.textTertiary.opacity(0.6))
                    .frame(height: 8)
                    .frame(maxHeight: .infinity, alignment: .bottom)
                ForEach(song.phrases) { phrase in
                    VStack(spacing: 0) {
                        Image(systemName: phrase.systemImage)
                            .font(.system(size: 11, weight: .bold))
                            .frame(height: 14)
                        Rectangle().frame(width: 2)
                    }
                    .foregroundStyle(phrase.tint)
                    .frame(width: 14)
                    .offset(x: phrase.time * scale - 7)
                }
                Rectangle()
                    .fill(.white)
                    .frame(width: 2)
                    .offset(x: min(currentTime * scale, width) - 1)
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0).onChanged { value in
                    guard scale > 0 else { return }
                    onSeek(min(max(0, value.location.x / scale), duration))
                }
            )
        }
        .accessibilityElement()
        .accessibilityLabel("Song map, \(song.phrases.count) phrase changes")
    }
}

extension CoachSong.Phrase {
    var tint: Color {
        switch acknowledged {
        case true?: Theme.Color.speedGreen
        case false?: Theme.Color.speedOrange
        case nil: Theme.Color.textTertiary
        }
    }

    var systemImage: String {
        switch acknowledged {
        case true?: "checkmark.circle.fill"
        case false?: "circle"
        case nil: "eye.slash"
        }
    }
}

private struct LoudnessShape: Shape {
    let beats: [Double]
    let energy: [Double]
    let duration: Double

    func path(in rect: CGRect) -> Path {
        guard duration > 0, let first = beats.first, let last = beats.last else { return Path() }
        func x(_ time: Double) -> CGFloat { rect.minX + rect.width * CGFloat(time / duration) }
        return Path { path in
            path.move(to: CGPoint(x: x(first), y: rect.maxY))
            for (beat, level) in zip(beats, energy) {
                path.addLine(to: CGPoint(x: x(beat), y: rect.maxY - rect.height * CGFloat(level)))
            }
            path.addLine(to: CGPoint(x: x(last), y: rect.maxY))
            path.closeSubpath()
        }
    }
}

private struct TickShape: Shape {
    let times: [Double]
    let duration: Double

    func path(in rect: CGRect) -> Path {
        Path { path in
            guard duration > 0 else { return }
            for time in times {
                let x = rect.width * CGFloat(time / duration)
                path.addRect(CGRect(x: x - 0.5, y: rect.minY, width: 1, height: rect.height))
            }
        }
    }
}

/// The Song page of the coach panel: the map, then each phrase change.
struct CoachSongPage: View {
    let song: CoachSong
    let chanceRate: Double?
    let currentTime: Double
    let duration: Double
    let onSeek: (Double) -> Void
    let onPlay: (Double) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(headline)
                .font(.system(.caption, design: .rounded, weight: .semibold))
                .foregroundStyle(Theme.Color.textSecondary)
            CoachSongMap(song: song, currentTime: currentTime, duration: duration, onSeek: onSeek)
                .frame(height: 64)
            ScrollView {
                LazyVStack(spacing: 8) {
                    ForEach(song.phrases) { phrase in
                        row(phrase)
                    }
                    if let chanceRate {
                        Text(
                            """
                            The coach also credits about \(Int((chanceRate * 100).rounded()))% of moments that \
                            aren't phrase changes, so read one mark lightly and the pattern seriously.
                            """
                        )
                        .font(Theme.Font.caption)
                        .foregroundStyle(Theme.Color.textTertiary)
                    }
                }
            }
        }
    }

    private var headline: String {
        let score = song.phraseScore
        return [
            "\(Int(song.bpm.rounded())) BPM",
            song.feel.map { "\($0) feel" },
            score.seen > 0 ? "\(score.marked) of \(score.seen) phrase changes marked" : nil
        ]
        .compactMap { $0 }
        .joined(separator: " · ")
    }

    private func row(_ phrase: CoachSong.Phrase) -> some View {
        Button { onPlay(phrase.time) } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Image(systemName: phrase.systemImage).foregroundStyle(phrase.tint)
                    Text(LibraryFormatter.position(phrase.time)).font(Theme.Font.timestamp)
                    Text(phrase.kindLabel)
                    Spacer(minLength: 4)
                    Text(phrase.verdict).foregroundStyle(phrase.tint)
                }
                .font(.system(.caption, design: .rounded, weight: .semibold))
                .foregroundStyle(Theme.Color.textPrimary)
                Text(phrase.how)
                    .font(.subheadline)
                    .foregroundStyle(Theme.Color.textSecondary)
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(Theme.Color.surfaceElevated, in: RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
    }
}
