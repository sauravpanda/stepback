import AVFoundation
import Foundation

/// Loops one bar of samples until told to stop. A seam, so the metronome's
/// starting and stopping can be tested without audio hardware.
@MainActor
protocol MetronomeOutput: AnyObject {
    var isRunning: Bool { get }
    /// Whether sound is coming out of the phone itself.
    var isOnBuiltInSpeaker: Bool { get }
    /// Seconds of the loop that have been heard since it started; nil until
    /// the first of it has been rendered.
    var elapsed: Double? { get }
    /// Takes the audio session. Slow the first time, so not on the main thread.
    func activateSession() async
    /// Loops `samples` from their start, replacing whatever was playing.
    func loop(_ samples: [Float]) throws
    func stop()
    /// Re-reads anything that depends on where the sound is going.
    func refreshRoute()
    /// Starts over with a new engine, after the system threw the old one away.
    func rebuild()
}

/// A song-free metronome for drilling a count on its own.
///
/// One 8-count of clicks is rendered up front and looped by an
/// `AVAudioPlayerNode`, so every click is placed to the sample by the audio
/// hardware. A timer firing a click per beat would land with the main
/// queue's jitter — tens of milliseconds, plainly audible as a wobble in
/// exactly the timing this screen exists to teach.
@MainActor
final class MetronomeEngine: ObservableObject {

    static let sampleRate = MetronomeMixer.renderSampleRate
    static let tempoRange: ClosedRange<Double> = 60...160
    /// Louder than the click mixed under music: here it's the only sound.
    static let gain = 0.9

    /// Something the system did to the sound.
    enum AudioEvent: Equatable {
        /// A phone call, an alarm, or another app's music.
        case interrupted
        /// Headphones pulled out or switched off.
        case outputLost
        case routeChanged
        /// The hardware changed underneath the engine, which stops itself.
        case configurationChanged
        case servicesReset
    }

    /// True from the tap on Start, a moment before the first click.
    @Published private(set) var isPlaying = false
    /// Whether the last start failed, so the screen can say so.
    @Published private(set) var startFailed = false
    /// Seconds per beat of the loop that's playing, measured from its
    /// rendered length so the visuals can't drift from the audio.
    private(set) var beatPeriod: Double = 60 / 100
    /// The start in progress, if any. Readable so tests can wait for it.
    private(set) var starting: Task<Void, Never>?

    private let output: MetronomeOutput
    private var samples: [Float] = []
    private var startedOnBuiltInSpeaker = true
    private var observers: [NSObjectProtocol] = []

    init(output: MetronomeOutput? = nil) {
        self.output = output ?? LoopingAudioOutput()
        observeAudio()
    }

    deinit {
        starting?.cancel()
        observers.forEach(NotificationCenter.default.removeObserver)
    }

    /// Starts (or restarts, from count 1) a loop at `bpm` in `subdivision`.
    func start(bpm: Double, subdivision: CountSubdivision) {
        let samples = MetronomeLoop.samples(
            bpm: bpm,
            subdivision: subdivision,
            beatsPerLoop: PhraseAnchor.countLength,
            sampleRate: Self.sampleRate,
            gain: Self.gain
        )
        guard !samples.isEmpty else { return }
        self.samples = samples
        beatPeriod = Double(samples.count) / Self.sampleRate / Double(PhraseAnchor.countLength)
        startFailed = false
        startLoop()
    }

    func stop() {
        starting?.cancel()
        starting = nil
        output.stop()
        isPlaying = false
    }

    /// Seconds of the loop that have been heard since it started.
    var elapsed: Double? {
        isPlaying ? output.elapsed : nil
    }

    private func startLoop() {
        starting?.cancel()
        // Already sounding: swap the loop without letting go of the audio.
        if isPlaying, output.isRunning {
            playLoop()
            return
        }
        isPlaying = true
        starting = Task { [weak self, output] in
            // An interruption leaves the session off, and nothing else in
            // the app turns it back on.
            await output.activateSession()
            guard !Task.isCancelled, let self else { return }
            starting = nil
            playLoop()
        }
    }

    private func playLoop() {
        do {
            try output.loop(samples)
            startedOnBuiltInSpeaker = output.isOnBuiltInSpeaker
        } catch {
            stop()
            startFailed = true
        }
    }

    // MARK: - Interruptions and routes

    /// Stops for the same things the playlist player does, and doesn't
    /// start itself again: a click coming back unasked after a phone call
    /// is a surprise.
    func handle(_ event: AudioEvent) {
        switch event {
        case .interrupted, .outputLost:
            stop()
        case .routeChanged:
            output.refreshRoute()
        case .configurationChanged:
            // A start still under way picks up the new hardware by itself.
            guard isPlaying, starting == nil, !output.isRunning else { return }
            // Can arrive ahead of `outputLost`; don't blurt a click out loud
            // in between.
            if !startedOnBuiltInSpeaker, output.isOnBuiltInSpeaker {
                stop()
            } else {
                startLoop()
            }
        case .servicesReset:
            stop()
            output.rebuild()
        }
    }

    nonisolated static func event(for note: Notification) -> AudioEvent? {
        switch note.name {
        case AVAudioSession.interruptionNotification:
            let type = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            return type == AVAudioSession.InterruptionType.began.rawValue ? .interrupted : nil
        case AVAudioSession.routeChangeNotification:
            let reason = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
            let isLost = reason == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue
            return isLost ? .outputLost : .routeChanged
        case .AVAudioEngineConfigurationChange:
            return .configurationChanged
        case AVAudioSession.mediaServicesWereResetNotification:
            return .servicesReset
        default:
            return nil
        }
    }

    /// These are posted from the audio system's own threads. Hop over
    /// without waiting: blocking one of them on the main thread can
    /// deadlock, because the engine takes the same locks.
    private func observeAudio() {
        let names: [Notification.Name] = [
            AVAudioSession.interruptionNotification,
            AVAudioSession.routeChangeNotification,
            .AVAudioEngineConfigurationChange,
            AVAudioSession.mediaServicesWereResetNotification
        ]
        observers = names.map { name in
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil) { [weak self] note in
                guard let event = Self.event(for: note) else { return }
                Task { @MainActor in self?.handle(event) }
            }
        }
    }
}

// MARK: - Audio engine

/// The real output: one player node looping one buffer.
@MainActor
final class LoopingAudioOutput: MetronomeOutput {

    enum Failure: Error {
        case noBuffer
        case engineStopped
    }

    private struct Graph {
        let engine: AVAudioEngine
        let player = AVAudioPlayerNode()
    }

    private let makeEngine: () -> AVAudioEngine
    /// Built on the first start: it reaches for the audio hardware, which
    /// launching the app has no reason to wait for.
    private var graph: Graph?
    /// How long sound takes to reach the ear once rendered: next to nothing
    /// from the speaker, a noticeable fraction of a beat over Bluetooth.
    /// Kept, because it's needed every frame and the session is slow to ask.
    private var latency: Double = 0

    init(makeEngine: @escaping () -> AVAudioEngine = { AVAudioEngine() }) {
        self.makeEngine = makeEngine
    }

    var isRunning: Bool { graph?.engine.isRunning ?? false }

    var isOnBuiltInSpeaker: Bool {
        AVAudioSession.sharedInstance().currentRoute.outputs.allSatisfy { $0.portType == .builtInSpeaker }
    }

    func activateSession() async {
        await Task.detached(priority: .userInitiated) {
            // The same settings the app launches with.
            let session = AVAudioSession.sharedInstance()
            try? session.setCategory(.playback, mode: .moviePlayback)
            try? session.setActive(true)
        }.value
    }

    func loop(_ samples: [Float]) throws {
        guard let format = AVAudioFormat(standardFormatWithSampleRate: MetronomeEngine.sampleRate, channels: 1),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)),
              let channel = buffer.floatChannelData else { throw Failure.noBuffer }
        samples.withUnsafeBufferPointer { source in
            guard let base = source.baseAddress else { return }
            channel[0].update(from: base, count: samples.count)
        }
        buffer.frameLength = AVAudioFrameCount(samples.count)

        let graph = graph ?? makeGraph(format: format)
        self.graph = graph
        graph.player.stop()
        if !graph.engine.isRunning { try graph.engine.start() }
        refreshRoute()
        graph.player.scheduleBuffer(buffer, at: nil, options: .loops)
        // Playing on a stopped engine is a crash, not an error, and a route
        // change can stop it at any moment.
        guard graph.engine.isRunning else { throw Failure.engineStopped }
        graph.player.play()
    }

    func stop() {
        graph?.player.stop()
        graph?.engine.stop()
    }

    func refreshRoute() {
        latency = AVAudioSession.sharedInstance().outputLatency
    }

    func rebuild() {
        graph = nil
    }

    var elapsed: Double? {
        guard let graph, graph.engine.isRunning,
              let nodeTime = graph.player.lastRenderTime,
              let playerTime = graph.player.playerTime(forNodeTime: nodeTime) else { return nil }
        return MetronomeLoop.heard(
            rendered: Double(playerTime.sampleTime) / playerTime.sampleRate,
            age: nodeTime.isHostTimeValid
                ? AVAudioTime.seconds(forHostTime: mach_absolute_time()) - AVAudioTime.seconds(forHostTime: nodeTime.hostTime)
                : 0,
            latency: latency
        )
    }

    private func makeGraph(format: AVAudioFormat) -> Graph {
        let graph = Graph(engine: makeEngine())
        graph.engine.attach(graph.player)
        graph.engine.connect(graph.player, to: graph.engine.mainMixerNode, format: format)
        return graph
    }
}

/// The pure parts of the metronome: what one loop sounds like, and where
/// the beats fall around a moment in it.
enum MetronomeLoop {

    /// The metronome counts its swing in twos: "1 & a 2, 3 & a 4". The
    /// click, the lane and the menu all read it from here.
    static let phrasing: SwingPhrasing = .pairs

    /// One loop of `beatsPerLoop` beats, clicked with the same tiers as the
    /// Listen tab's click track. An even number of beats keeps the pairs
    /// whole where the loop starts over.
    static func samples(
        bpm: Double,
        subdivision: CountSubdivision,
        beatsPerLoop: Int,
        sampleRate: Double,
        gain: Double
    ) -> [Float] {
        guard bpm > 0, beatsPerLoop > 0 else { return [] }
        let period = 60 / bpm
        // One beat past the loop's end, so the last beat has an interval
        // to subdivide; that closing click itself falls outside the buffer.
        let beats = (0...beatsPerLoop).map { Double($0) * period }
        let plan = PhraseGrid.clickPlan(
            beatTimes: beats,
            subdivision: subdivision,
            anchor: 0,
            beatsPerMeasure: beatsPerLoop,
            phrasing: phrasing
        )
        return MetronomeMixer.renderClickTrack(
            beatTimes: plan.times,
            downbeatIndices: plan.downbeats,
            duration: Double(beatsPerLoop) * period,
            subdivisionIndices: plan.subdivisions,
            sampleRate: sampleRate,
            gain: gain
        )
    }

    /// How much of the loop has reached the ear.
    ///
    /// The render clock only moves once per hardware buffer, in steps big
    /// enough to make the lane judder, so the time since (`age`, negative
    /// while that buffer is still waiting its turn) carries it smoothly
    /// between them. The output path's latency comes off, or the lane would
    /// cross the line before the click is heard.
    static func heard(rendered: Double, age: Double, latency: Double) -> Double {
        max(0, rendered + age - latency)
    }

    /// Which beat `elapsed` is in, counting from 0 at the start.
    static func beatIndex(at elapsed: Double, period: Double) -> Int {
        guard period > 0 else { return 0 }
        return max(0, Int((elapsed / period).rounded(.down)))
    }

    /// The beat grid the count lane needs around `elapsed`: a beat before
    /// the window through a beat after it, and which of them is a "1".
    static func beats(
        around elapsed: Double,
        period: Double,
        window: ClosedRange<Double>,
        countLength: Int
    ) -> LoopBeats {
        guard period > 0, countLength > 0 else { return LoopBeats(times: [], anchorIndex: 0) }
        let first = max(0, Int(((elapsed + window.lowerBound) / period).rounded(.down)) - 1)
        let last = max(first + 1, Int(((elapsed + window.upperBound) / period).rounded(.up)) + 1)
        let times = (first...last).map { Double($0) * period }
        return LoopBeats(times: times, anchorIndex: (countLength - first % countLength) % countLength)
    }
}

/// A slice of the metronome's endless grid.
struct LoopBeats: Equatable {
    let times: [Double]
    /// Index into `times` of a beat counted "1".
    let anchorIndex: Int
}
