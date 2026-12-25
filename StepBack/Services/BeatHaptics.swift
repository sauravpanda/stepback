import AVFoundation
import CoreHaptics
import Foundation

/// Plays pulses at exact moments. A seam, so scheduling can be tested
/// without the hardware.
@MainActor
protocol BeatPulseOutput: AnyObject {
    /// Gets ready to play. Cheap when already running; false if it can't.
    func prepare() -> Bool
    func play(isOne: Bool, after delay: Double)
    /// Drops every pulse that hasn't played yet.
    func cancelPending()
    func shutDown()
}

/// Taps the beat into the user's hand while a track plays.
///
/// Pulses are queued a second or so ahead against the player's own clock,
/// so their timing doesn't depend on how busy the main thread is or how
/// often the screen redraws. Whenever that clock changes speed, stops or
/// jumps, everything queued is dropped and worked out again.
@MainActor
final class BeatHaptics: ObservableObject {

    struct Settings: Equatable {
        var isActive = false
        var beatTimes: [Double] = []
        /// Indices of the beats that get the strong pulse.
        var ones: Set<Int> = []
        /// Track time where pulses stop.
        var limit: Double?
    }

    static var isSupported: Bool {
        CHHapticEngine.capabilitiesForHardware().supportsHaptics
    }

    /// How far ahead pulses are queued, and how often the queue is topped
    /// up. The gap between them is how long the main thread may stall
    /// before a beat goes missing.
    private static let horizon = 1.5
    private static let topUpInterval = Duration.milliseconds(400)
    /// A beat that pulsed this recently isn't pulsed again when the clock
    /// changes, or dragging the speed slider would stutter.
    private static let repeatGuard = 0.15

    private struct Queued {
        let beatIndex: Int
        let fireTime: Double
    }

    private let output: BeatPulseOutput
    private let now: () -> Double
    private var settings = Settings()
    private var position: () -> PlaybackPosition? = { nil }
    private var queued: [Queued] = []
    private var topUp: Task<Void, Never>?
    private var clockObservers: [NSObjectProtocol] = []

    init(
        output: BeatPulseOutput? = nil,
        now: @escaping () -> Double = { CMClockGetTime(CMClockGetHostTimeClock()).seconds }
    ) {
        self.output = output ?? CoreHapticsPulseOutput()
        self.now = now
    }

    deinit {
        topUp?.cancel()
        clockObservers.forEach(NotificationCenter.default.removeObserver)
    }

    // MARK: - Control

    func update(_ newSettings: Settings, player: AVPlayer) {
        update(newSettings) { [weak player] in player?.playbackPosition }
    }

    func update(_ newSettings: Settings, position: @escaping () -> PlaybackPosition?) {
        settings = newSettings
        self.position = position
        guard newSettings.isActive else {
            stop()
            return
        }
        observeClock()
        reschedule()
        startToppingUp()
    }

    func stop() {
        settings.isActive = false
        topUp?.cancel()
        topUp = nil
        clockObservers.forEach(NotificationCenter.default.removeObserver)
        clockObservers = []
        queued = []
        output.cancelPending()
        output.shutDown()
    }

    /// Starts over from where the player is now.
    func reschedule() {
        let moment = now()
        output.cancelPending()
        queued.removeAll { $0.fireTime > moment }
        schedule()
    }

    /// Queues any beats that have come within reach since last time.
    func schedule() {
        guard settings.isActive, let position = position(), position.rate > 0, output.prepare() else { return }
        let moment = now()
        queued.removeAll { $0.fireTime < moment - Self.repeatGuard }
        let pulses = BeatPulsePlanner.pulses(
            beatTimes: settings.beatTimes,
            ones: settings.ones,
            position: position,
            horizon: Self.horizon,
            limit: settings.limit
        )
        for pulse in pulses where !queued.contains(where: { $0.beatIndex == pulse.beatIndex }) {
            output.play(isOne: pulse.isOne, after: pulse.delay)
            queued.append(Queued(beatIndex: pulse.beatIndex, fireTime: moment + pulse.delay))
        }
    }

    // MARK: - Following the clock

    private func startToppingUp() {
        guard topUp == nil else { return }
        topUp = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: Self.topUpInterval)
                guard !Task.isCancelled else { return }
                self?.schedule()
            }
        }
    }

    /// The player's timebase announces every play, pause, stall, speed
    /// change and seek, whoever caused it. Any timebase will do as the
    /// sender: another player's only costs a harmless reschedule, and the
    /// played item is replaced whenever the click is switched on or off.
    ///
    /// These are posted from the player's own threads, while it holds a lock
    /// that reading the current time needs. Observing on the main queue
    /// would make it wait for the main thread with that lock held, and
    /// freeze the app if the main thread was asking for the time. So take
    /// the notification where it lands and hop over without waiting.
    private func observeClock() {
        guard clockObservers.isEmpty else { return }
        let names = [kCMTimebaseNotification_EffectiveRateChanged, kCMTimebaseNotification_TimeJumped]
        clockObservers = names.map { name in
            NotificationCenter.default.addObserver(
                forName: Notification.Name(name as String),
                object: nil,
                queue: nil
            ) { [weak self] _ in
                Task { @MainActor in self?.reschedule() }
            }
        }
    }
}

extension AVPlayer {
    /// Read from the item's timebase: unlike `rate`, its effective rate is
    /// zero while the player is still waiting to start.
    var playbackPosition: PlaybackPosition? {
        guard let timebase = currentItem?.timebase else { return nil }
        return PlaybackPosition(
            time: CMTimebaseGetTime(timebase).seconds,
            rate: CMTimebaseGetEffectiveRate(timebase)
        )
    }
}

// MARK: - Core Haptics

/// The real output. Every failure is swallowed: a missing pulse is not
/// worth interrupting the music for, and the next top-up tries again.
@MainActor
final class CoreHapticsPulseOutput: BeatPulseOutput {

    private struct Pending {
        let player: CHHapticPatternPlayer
        let startTime: Double
    }

    private var engine: CHHapticEngine?
    private var isRunning = false
    private var pending: [Pending] = []

    func prepare() -> Bool {
        if isRunning { return true }
        guard BeatHaptics.isSupported else { return false }
        do {
            let engine = try engine ?? makeEngine()
            self.engine = engine
            try engine.start()
            isRunning = true
        } catch {
            isRunning = false
        }
        return isRunning
    }

    func play(isOne: Bool, after delay: Double) {
        guard isRunning, let engine else { return }
        let event = CHHapticEvent(
            eventType: .hapticTransient,
            parameters: [
                CHHapticEventParameter(parameterID: .hapticIntensity, value: isOne ? 1 : 0.5),
                CHHapticEventParameter(parameterID: .hapticSharpness, value: isOne ? 0.6 : 0.3)
            ],
            relativeTime: 0
        )
        do {
            let player = try engine.makePlayer(with: CHHapticPattern(events: [event], parameters: []))
            let current = engine.currentTime
            let startTime = current + delay
            try player.start(atTime: delay > 0 ? startTime : CHHapticTimeImmediate)
            // Kept until well past its moment: a released player goes quiet.
            pending.removeAll { $0.startTime < current - 1 }
            pending.append(Pending(player: player, startTime: startTime))
        } catch {
            isRunning = false
        }
    }

    func cancelPending() {
        if isRunning, let engine {
            let current = engine.currentTime
            for item in pending where item.startTime > current {
                try? item.player.cancel()
            }
        }
        pending = []
    }

    func shutDown() {
        pending = []
        guard isRunning else { return }
        isRunning = false
        engine?.stop()
    }

    private func makeEngine() throws -> CHHapticEngine {
        let engine = try CHHapticEngine()
        engine.playsHapticsOnly = true
        // The system stops the engine on backgrounding and interruptions.
        engine.stoppedHandler = { [weak self] _ in
            Task { @MainActor in self?.engineStopped() }
        }
        engine.resetHandler = { [weak self] in
            Task { @MainActor in self?.engineStopped() }
        }
        return engine
    }

    private func engineStopped() {
        isRunning = false
        pending = []
    }
}
