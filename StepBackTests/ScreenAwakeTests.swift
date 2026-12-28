@testable import StepBack
import UIKit
import XCTest

@MainActor
final class ScreenAwakeTests: XCTestCase {

    func testAViewLeavingDoesNotSwitchOffTheOneArriving() {
        let listen = UUID()
        let metronome = UUID()
        ScreenAwake.set(true, for: metronome)
        ScreenAwake.set(true, for: listen)
        ScreenAwake.set(false, for: metronome)
        ScreenAwake.set(false, for: metronome)
        XCTAssertTrue(UIApplication.shared.isIdleTimerDisabled)
        ScreenAwake.set(false, for: listen)
        XCTAssertFalse(UIApplication.shared.isIdleTimerDisabled)
    }
}
