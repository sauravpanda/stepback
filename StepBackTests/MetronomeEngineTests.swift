import AVFoundation
@testable import StepBack
import XCTest

@MainActor
final class MetronomeEngineTests: XCTestCase {

    private final class FakeOutput: MetronomeOutput {
        struct Refused: Error {}

        var isRunning = false
        var isOnBuiltInSpeaker = true
        var elapsed: Double? = 1
        var refuses = false
        private(set) var loops: [Int] = []
        private(set) var activations = 0
        private(set) var rebuilds = 0
        private(set) var routeRefreshes = 0

        func activateSession() async { activations += 1 }
        func loop(_ samples: [Float]) throws {
            if refuses { throw Refused() }
            loops.append(samples.count)
            isRunning = true
        }
        func stop() { isRunning = false }
        func refreshRoute() { routeRefreshes += 1 }
        func rebuild() { rebuilds += 1 }
    }

    private let output = FakeOutput()
    private lazy var engine = MetronomeEngine(output: output)

    private func startPlaying(bpm: Double = 120) async {
        engine.start(bpm: bpm, subdivision: .swung)
        await engine.starting?.value
    }

    // MARK: - Starting and stopping

    func testStartTakesTheSessionThenLoopsOneEight() async {
        await startPlaying()
        XCTAssertTrue(engine.isPlaying)
        XCTAssertEqual(output.activations, 1)
        XCTAssertEqual(output.loops, [176_400])
        XCTAssertEqual(engine.beatPeriod, 0.5, accuracy: 1e-9)
    }

    func testStoppingBeforeTheSessionIsReadyNeverSounds() async {
        engine.start(bpm: 120, subdivision: .swung)
        let starting = engine.starting
        engine.stop()
        await starting?.value
        XCTAssertFalse(engine.isPlaying)
        XCTAssertEqual(output.loops, [])
    }

    func testChangingTempoWhilePlayingSwapsTheLoopWithoutLettingGo() async {
        await startPlaying()
        engine.start(bpm: 60, subdivision: .quarter)
        XCTAssertTrue(engine.isPlaying)
        XCTAssertEqual(output.loops, [176_400, 352_800])
        XCTAssertEqual(output.activations, 1)
    }

    func testAFailedStartIsReportedAndClearedByTheNext() async {
        output.refuses = true
        await startPlaying()
        XCTAssertFalse(engine.isPlaying)
        XCTAssertTrue(engine.startFailed)

        output.refuses = false
        await startPlaying()
        XCTAssertTrue(engine.isPlaying)
        XCTAssertFalse(engine.startFailed)
    }

    func testNoPositionOnceStopped() async {
        await startPlaying()
        XCTAssertEqual(engine.elapsed, 1)
        engine.stop()
        XCTAssertNil(engine.elapsed)
    }

    // MARK: - Interruptions and routes

    func testInterruptionStopsAndStaysStopped() async {
        await startPlaying()
        engine.handle(.interrupted)
        XCTAssertFalse(engine.isPlaying)
        XCTAssertFalse(output.isRunning)
        XCTAssertEqual(output.loops.count, 1)
    }

    func testInterruptionCancelsAStartUnderWay() async {
        engine.start(bpm: 120, subdivision: .swung)
        let starting = engine.starting
        engine.handle(.interrupted)
        await starting?.value
        XCTAssertEqual(output.loops, [])
    }

    func testNewHardwarePicksTheLoopBackUp() async {
        await startPlaying()
        // Headphones plugged in: the engine has stopped itself.
        output.isRunning = false
        output.isOnBuiltInSpeaker = false
        engine.handle(.configurationChanged)
        await engine.starting?.value
        XCTAssertTrue(engine.isPlaying)
        XCTAssertEqual(output.loops, [176_400, 176_400])
    }

    func testLosingHeadphonesNeverMovesTheClickToTheSpeaker() async {
        output.isOnBuiltInSpeaker = false
        await startPlaying()
        output.isRunning = false
        output.isOnBuiltInSpeaker = true
        engine.handle(.configurationChanged)
        engine.handle(.outputLost)
        await engine.starting?.value
        XCTAssertFalse(engine.isPlaying)
        XCTAssertEqual(output.loops.count, 1)
    }

    func testConfigurationChangeIsIgnoredWhenStillRunningOrStopped() async {
        engine.handle(.configurationChanged)
        XCTAssertFalse(engine.isPlaying)
        await startPlaying()
        engine.handle(.configurationChanged)
        XCTAssertNil(engine.starting)
        XCTAssertEqual(output.loops.count, 1)
    }

    func testRouteChangeOnlyRefreshesLatency() async {
        await startPlaying()
        engine.handle(.routeChanged)
        XCTAssertTrue(engine.isPlaying)
        XCTAssertEqual(output.routeRefreshes, 1)
    }

    func testServicesResetBuildsANewEngine() async {
        await startPlaying()
        engine.handle(.servicesReset)
        XCTAssertFalse(engine.isPlaying)
        XCTAssertEqual(output.rebuilds, 1)
    }

    func testSystemNotificationsMapToEvents() {
        func event(_ name: Notification.Name, _ info: [String: UInt] = [:]) -> MetronomeEngine.AudioEvent? {
            MetronomeEngine.event(for: Notification(name: name, userInfo: info))
        }
        let interruption = AVAudioSession.interruptionNotification
        let route = AVAudioSession.routeChangeNotification
        XCTAssertEqual(
            event(interruption, [AVAudioSessionInterruptionTypeKey: AVAudioSession.InterruptionType.began.rawValue]),
            .interrupted
        )
        XCTAssertNil(
            event(interruption, [AVAudioSessionInterruptionTypeKey: AVAudioSession.InterruptionType.ended.rawValue])
        )
        XCTAssertEqual(
            event(route, [AVAudioSessionRouteChangeReasonKey: AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue]),
            .outputLost
        )
        XCTAssertEqual(
            event(route, [AVAudioSessionRouteChangeReasonKey: AVAudioSession.RouteChangeReason.newDeviceAvailable.rawValue]),
            .routeChanged
        )
        XCTAssertEqual(event(.AVAudioEngineConfigurationChange), .configurationChanged)
        XCTAssertEqual(event(AVAudioSession.mediaServicesWereResetNotification), .servicesReset)
    }

    func testAPostedInterruptionReachesTheMetronome() async {
        await startPlaying()
        // From another thread, as the system does.
        await Task.detached {
            NotificationCenter.default.post(
                name: AVAudioSession.interruptionNotification,
                object: nil,
                userInfo: [AVAudioSessionInterruptionTypeKey: AVAudioSession.InterruptionType.began.rawValue]
            )
        }.value
        for _ in 0..<100 where engine.isPlaying {
            try? await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertFalse(engine.isPlaying)
    }

    // MARK: - Staying in time

    /// Five minutes through the real engine and player node, rendered
    /// faster than real time at a different rate from the loop's own, as on
    /// a phone. Every beat must still be where the screen thinks it is.
    func testFiveMinutesOfLoopingStaysOnTheBeat() throws {
        let rate = 48_000.0
        let bpm = 97.0
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1))
        let audio = AVAudioEngine()
        try audio.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 4_096)
        let output = LoopingAudioOutput { audio }
        let samples = MetronomeLoop.samples(
            bpm: bpm, subdivision: .quarter, beatsPerLoop: 8, sampleRate: MetronomeEngine.sampleRate, gain: 0.9
        )
        try output.loop(samples)
        let period = Double(samples.count) / MetronomeEngine.sampleRate / 8

        let onsets = try clickOnsets(from: audio, seconds: 300)
        XCTAssertEqual(onsets.count, Int(300 / period) + 1)
        let first = try XCTUnwrap(onsets.first)
        for (beat, onset) in onsets.enumerated() {
            XCTAssertEqual(onset - first, Double(beat) * period, accuracy: 0.0005, "beat \(beat)")
        }
        // And the whole run is at the tempo asked for.
        XCTAssertEqual(period, 60 / bpm, accuracy: 60 / bpm * 1e-5)
    }

    /// Seconds at which the sound comes up out of silence.
    private func clickOnsets(from audio: AVAudioEngine, seconds: Double) throws -> [Double] {
        let format = audio.manualRenderingFormat
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4_096))
        let total = Int(seconds * format.sampleRate)
        // Longer than a click, shorter than the gap between two.
        let quiet = Int(0.1 * format.sampleRate)
        var onsets: [Double] = []
        var rendered = 0
        var lastLoud = -quiet
        while rendered < total {
            let frames = AVAudioFrameCount(min(4_096, total - rendered))
            XCTAssertEqual(try audio.renderOffline(frames, to: buffer), .success)
            let channel = try XCTUnwrap(buffer.floatChannelData)[0]
            for frame in 0..<Int(buffer.frameLength) where abs(channel[frame]) > 0.05 {
                let position = rendered + frame
                if position - lastLoud >= quiet { onsets.append(Double(position) / format.sampleRate) }
                lastLoud = position
            }
            rendered += Int(buffer.frameLength)
        }
        return onsets
    }
}
