import AVFoundation
@testable import StepBack
import XCTest

@MainActor
final class BeatHapticsTests: XCTestCase {

    private final class FakeOutput: BeatPulseOutput {
        struct Pulse: Equatable {
            let isOne: Bool
            let delay: Double
        }

        var canPlay = true
        var pending: [Pulse] = []
        var playedCount = 0
        var isShutDown = false

        func prepare() -> Bool { canPlay }

        func play(isOne: Bool, after delay: Double) {
            pending.append(Pulse(isOne: isOne, delay: delay))
            playedCount += 1
        }

        func cancelPending() { pending = [] }
        func shutDown() { isShutDown = true }
    }

    /// A player and wall clock moved by hand.
    private final class FakeClock {
        var now = 100.0
        var position: PlaybackPosition?

        func advance(_ seconds: Double) {
            now += seconds
            position = position.map { PlaybackPosition(time: $0.time + seconds * $0.rate, rate: $0.rate) }
        }
    }

    private let output = FakeOutput()
    private let clock = FakeClock()
    private lazy var haptics = BeatHaptics(output: output, now: { [clock] in clock.now })

    /// 120 BPM, with a 1 every eight beats.
    private let beatTimes = (0..<64).map { Double($0) * 0.5 }

    private func start(at time: Double = 0, rate: Double = 1, limit: Double? = nil) {
        clock.position = PlaybackPosition(time: time, rate: rate)
        haptics.update(
            BeatHaptics.Settings(
                isActive: true, beatTimes: beatTimes, ones: Set(stride(from: 0, to: 64, by: 8)), limit: limit
            ),
            position: { [clock] in clock.position }
        )
    }

    override func tearDown() async throws {
        haptics.stop()
    }

    // MARK: - Planning

    private func delays(rate: Double, from time: Double = 0.25, horizon: Double = 2) -> [Double] {
        BeatPulsePlanner.pulses(
            beatTimes: beatTimes, ones: [], position: PlaybackPosition(time: time, rate: rate), horizon: horizon
        ).map(\.delay)
    }

    func testPulsesLandOnTheBeatAtEverySpeed() {
        XCTAssertEqual(delays(rate: 1), [0.25, 0.75, 1.25, 1.75])
        XCTAssertEqual(delays(rate: 0.5), [0.5, 1.5])
        XCTAssertEqual(delays(rate: 2, horizon: 1), [0.125, 0.375, 0.625, 0.875])
        for rate in [0.25, 0.6, 0.75, 1.25, 1.5] {
            for (index, delay) in delays(rate: rate).enumerated() {
                XCTAssertEqual(0.25 + delay * rate, beatTimes[index + 1], accuracy: 1e-9, "at \(rate)×")
            }
        }
    }

    func testNothingIsPlannedWhileStopped() {
        XCTAssertEqual(delays(rate: 0), [])
    }

    func testABeatExactlyAtTheStartStillPulsesButAPastOneDoesnt() {
        XCTAssertEqual(delays(rate: 1, from: 4.01, horizon: 0.1), [0])
        XCTAssertEqual(delays(rate: 1, from: 4.1, horizon: 0.1), [])
    }

    func testTheLimitIsExclusive() {
        let pulses = BeatPulsePlanner.pulses(
            beatTimes: beatTimes, ones: [], position: PlaybackPosition(time: 0.1, rate: 1), horizon: 5, limit: 1.5
        )
        XCTAssertEqual(pulses.map(\.beatIndex), [1, 2])
    }

    // MARK: - Scheduling

    func testOnlyTheOneIsStrong() {
        start(at: 3.4)
        XCTAssertEqual(output.pending.map(\.isOne), [false, true, false])
    }

    func testToppingUpNeverRepeatsOrDropsABeat() {
        for rate in [0.5, 1, 1.5] {
            output.playedCount = 0
            clock.now += 10
            start(rate: rate)
            for _ in 0..<20 {
                clock.advance(0.4)
                haptics.schedule()
            }
            // 8 seconds played, plus the 1.5 queued ahead.
            let reached = Int(9.5 * rate / 0.5) + 1
            XCTAssertEqual(output.playedCount, reached, "at \(rate)×")
        }
    }

    func testChangingSpeedReplansWithoutRepeatingTheLastBeat() {
        start(at: 1)
        XCTAssertEqual(output.pending.first?.delay, 0)
        clock.advance(0.02)
        clock.position = PlaybackPosition(time: 1.02, rate: 0.5)
        haptics.reschedule()
        XCTAssertEqual(output.pending.count, 1)
        XCTAssertEqual(output.pending[0].delay, 0.96, accuracy: 1e-9)
    }

    func testPausingDropsWhatWasQueued() {
        start()
        clock.position = PlaybackPosition(time: 0.2, rate: 0)
        haptics.reschedule()
        XCTAssertEqual(output.pending, [])
    }

    func testSeekingReplansFromTheNewPlace() {
        start()
        clock.advance(0.3)
        clock.position = PlaybackPosition(time: 7.9, rate: 1)
        haptics.reschedule()
        XCTAssertEqual(output.pending.first?.isOne, true)
        XCTAssertEqual(output.pending[0].delay, 0.1, accuracy: 1e-9)
    }

    func testStoppingDropsEverythingAndStaysStopped() {
        start()
        haptics.stop()
        XCTAssertEqual(output.pending, [])
        XCTAssertTrue(output.isShutDown)
        haptics.reschedule()
        haptics.schedule()
        XCTAssertEqual(output.pending, [])
    }

    func testADeviceWithoutHapticsIsQuietlyLeftAlone() {
        output.canPlay = false
        start()
        XCTAssertEqual(output.playedCount, 0)
        let real = CoreHapticsPulseOutput()
        if !BeatHaptics.isSupported {
            XCTAssertFalse(real.prepare())
        }
        real.play(isOne: true, after: 0)
        real.cancelPending()
        real.shutDown()
    }

    // MARK: - Drills

    func testPulsesPlayADrillInAndThenStop() {
        var run = ListeningDrillState()
        XCTAssertNil(run.beatPulseLimit(loopEnd: nil))
        XCTAssertEqual(run.beatPulseLimit(loopEnd: 16), 16)
        run.begin(plan: ListeningDrillPlan(playbackStart: 0, scoredStarts: [4], revealUntil: 4, endTime: 8))
        XCTAssertEqual(run.beatPulseLimit(loopEnd: nil), 4)
        run.finish(toleranceSeconds: 0.2)
        XCTAssertNil(run.beatPulseLimit(loopEnd: nil))
        run.beginOpenEnded()
        XCTAssertEqual(run.beatPulseLimit(loopEnd: nil), 0, "Find the One gets no help")
    }

    // MARK: - A real player

    /// The rescheduling above is only as good as the notifications that
    /// trigger it, so drive an actual AVPlayer and call nothing by hand.
    func testARealPlayersPauseSpeedAndSeekAreFollowed() async throws {
        let url = try silentTrack(seconds: 30)
        defer { try? FileManager.default.removeItem(at: url) }
        let player = AVPlayer(url: url)
        let haptics = BeatHaptics(output: output)
        defer { haptics.stop() }
        haptics.update(
            BeatHaptics.Settings(isActive: true, beatTimes: beatTimes, ones: [0]), player: player
        )
        XCTAssertEqual(output.pending, [])

        player.playImmediately(atRate: 1)
        guard await eventually({ !self.output.pending.isEmpty }) else {
            throw XCTSkip("This simulator isn't advancing audio playback.")
        }
        player.pause()
        let paused = await eventually { self.output.pending.isEmpty }
        XCTAssertTrue(paused)

        player.playImmediately(atRate: 0.5)
        let resumed = await eventually { !self.output.pending.isEmpty }
        XCTAssertTrue(resumed)
        XCTAssertLessThanOrEqual(output.pending.count, 3, "beats are a second apart at half speed")

        await player.seek(to: CMTime(seconds: 29, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        haptics.stop()
        XCTAssertEqual(output.pending, [])
    }

    /// The player posts while holding a lock the main thread may be waiting
    /// for, so an observer that waits for the main thread freezes the app.
    func testClockNotificationsNeverWaitForTheMainThread() async {
        start()
        clock.position = PlaybackPosition(time: 0.2, rate: 0)
        let posted = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            NotificationCenter.default.post(
                name: Notification.Name(kCMTimebaseNotification_EffectiveRateChanged as String), object: nil
            )
            posted.signal()
        }
        // Holds the main thread, as reading the player's time would.
        let result = MainActor.assumeIsolated { posted.wait(timeout: .now() + 5) }
        XCTAssertEqual(result, .success)
        let followed = await eventually { self.output.pending.isEmpty }
        XCTAssertTrue(followed)
    }

    private func eventually(_ condition: () -> Bool) async -> Bool {
        for _ in 0..<100 {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return condition()
    }

    private func silentTrack(seconds: Double) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).wav")
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1))
        let frames = AVAudioFrameCount(seconds * format.sampleRate)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames))
        buffer.frameLength = frames
        let file = try AVAudioFile(forWriting: url, settings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 44_100, AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false
        ])
        try file.write(from: buffer)
        return url
    }
}
