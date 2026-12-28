import CoreGraphics
import Foundation

/// A clip's frames laid out in time, at the asset's own frame rate.
struct FrameTimeline: Equatable {

    static let fallbackFrameRate = 30.0
    /// How far inside a frame a snapped time lands. `CMTime(seconds:)` at
    /// 1/600 s truncates by up to 1.67 ms, so a time on or just past the
    /// boundary would show the frame before. Kept under half a frame, so
    /// snapping a snapped time gives the same frame.
    private var landingInset: Double { min(0.002, 0.45 / frameRate) }

    let duration: Double
    let frameRate: Double

    init(duration: Double, frameRate: Double) {
        self.duration = duration.isFinite ? max(0, duration) : 0
        self.frameRate = Self.usableFrameRate(frameRate)
    }

    /// Tracks can report 0 when the rate is unknown.
    static func usableFrameRate(_ rate: Double?) -> Double {
        guard let rate, rate.isFinite, rate > 0 else { return fallbackFrameRate }
        return rate
    }

    func clamp(_ time: Double) -> Double {
        time.isFinite ? min(duration, max(0, time)) : 0
    }

    /// The nearest frame's time, just inside that frame. The clip's start
    /// and end are kept exact so a loop can reach both.
    func snap(_ time: Double) -> Double {
        let clamped = clamp(time)
        guard clamped < duration else { return duration }
        let index = (clamped * frameRate).rounded()
        guard index > 0 else { return 0 }
        let start = index / frameRate
        return min(duration, start + landingInset)
    }
}

/// Maps time to x on a ruler whose playhead stays at the centre.
struct RulerScale: Equatable {

    /// Seconds shown either side of the playhead.
    static let halfWindow = 2.0
    /// Frame ticks closer than this merge into a grey bar.
    static let minimumTickSpacing: CGFloat = 2.5

    let width: CGFloat
    let center: Double

    var pointsPerSecond: CGFloat { max(1, width) / CGFloat(2 * Self.halfWindow) }

    func xPosition(of time: Double) -> CGFloat {
        width / 2 + CGFloat(time - center) * pointsPerSecond
    }

    func visibleRange(in timeline: FrameTimeline) -> ClosedRange<Double> {
        timeline.clamp(center - Self.halfWindow)...timeline.clamp(center + Self.halfWindow)
    }

    /// How many frames each tick stands for: 1 when there is room.
    func framesPerTick(frameRate: Double) -> Int {
        let spacing = pointsPerSecond / CGFloat(frameRate)
        return [1, 2, 5, 10, 20, 50].first { spacing * CGFloat($0) >= Self.minimumTickSpacing } ?? 100
    }

    /// Times of the visible frame ticks. Counted from the clip's start, so
    /// thinned ticks stay on the same frames as the ruler moves.
    func frameTicks(in timeline: FrameTimeline) -> [Double] {
        guard timeline.duration > 0 else { return [] }
        let step = framesPerTick(frameRate: timeline.frameRate)
        let perTick = Double(step) / timeline.frameRate
        let visible = visibleRange(in: timeline)
        let first = Int((visible.lowerBound / perTick).rounded(.up))
        let last = Int((visible.upperBound / perTick).rounded(.down))
        guard first <= last else { return [] }
        return (first...last).map { Double($0) * perTick }
    }
}

/// One drag along the ruler. The strip follows the finger, so dragging left
/// moves forward in time.
///
/// Tracks the unsnapped position, so slow drags still add up to whole
/// frames, and clamps as it goes, so reversing after hitting an end of the
/// clip responds at once.
struct RulerDrag: Equatable {
    private(set) var position: Double
    private var lastTranslation: CGFloat

    init(startingAt time: Double, translation: CGFloat) {
        position = time
        lastTranslation = translation
    }

    /// Returns the frame-snapped time to show.
    mutating func update(translation: CGFloat, scale: RulerScale, timeline: FrameTimeline) -> Double {
        let delta = Double((translation - lastTranslation) / scale.pointsPerSecond)
        lastTranslation = translation
        position = timeline.clamp(position - delta)
        return timeline.snap(position)
    }
}

/// Keeps a stream of seeks to one in flight and one waiting.
///
/// AVPlayer cancels a seek when another arrives, so issuing one per drag
/// event can leave the picture frozen until the finger stops. Here each seek
/// finishes, then jumps straight to the newest target.
struct SeekCoalescer {
    struct Request: Equatable {
        let id: Int
        let time: Double
    }

    private var inFlight: Request?
    private var pending: Double?
    private var nextID = 0

    var isBusy: Bool { inFlight != nil }

    /// Returns a seek to issue now, or nil if it has to wait its turn.
    mutating func request(_ time: Double) -> Request? {
        guard inFlight == nil else {
            pending = time
            return nil
        }
        return start(time)
    }

    /// Reports a seek done; returns the next to issue, if any. Completions
    /// of cancelled seeks are ignored.
    mutating func finished(_ request: Request) -> Request? {
        guard request == inFlight else { return nil }
        inFlight = nil
        guard let time = pending else { return nil }
        pending = nil
        return time == request.time ? nil : start(time)
    }

    /// Forgets everything, because another seek has taken over.
    mutating func cancel() {
        inFlight = nil
        pending = nil
    }

    private mutating func start(_ time: Double) -> Request {
        let request = Request(id: nextID, time: time)
        nextID += 1
        inFlight = request
        return request
    }
}
