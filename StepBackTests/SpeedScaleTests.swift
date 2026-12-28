@testable import StepBack
import XCTest

final class SpeedScaleTests: XCTestCase {

    func testEveryNotchIsTheNearestDoubleToItsDecimal() {
        for notch in 2...40 {
            let speed = SpeedScale.speed(atNotch: Double(notch))
            XCTAssertEqual(speed, Double(String(format: "%.2f", speed)))
            XCTAssertEqual(SpeedScale.snap(speed), speed)
        }
    }

    func testRepeatedNudgesDoNotDrift() {
        var speed = 0.1
        for _ in 0..<18 { speed = SpeedScale.nudge(speed, by: 1) }
        XCTAssertEqual(speed, 1.0)
        XCTAssertEqual(Theme.Color.speedPillColor(for: speed), Theme.Color.speedWhite)
        for _ in 0..<13 { speed = SpeedScale.nudge(speed, by: -1) }
        XCTAssertEqual(speed, 0.35)
    }

    func testSnapRoundsAndClamps() {
        XCTAssertEqual(SpeedScale.snap(0.37), 0.35)
        XCTAssertEqual(SpeedScale.snap(0.38), 0.4)
        XCTAssertEqual(SpeedScale.snap(0), SpeedScale.range.lowerBound)
        XCTAssertEqual(SpeedScale.snap(9), SpeedScale.range.upperBound)
        XCTAssertEqual(SpeedScale.snap(.nan), 1)
        XCTAssertEqual(SpeedScale.nudge(2, by: 1), 2)
    }

    func testPresetsAreOnTheScale() {
        for speed in SpeedPills.speeds {
            XCTAssertEqual(SpeedScale.snap(speed), speed)
        }
    }

    func testPreciseFormatAlwaysHasTwoDecimals() {
        XCTAssertEqual(SpeedFormatter.precise(1), "1.00×")
        XCTAssertEqual(SpeedFormatter.precise(0.35), "0.35×")
        XCTAssertEqual(SpeedFormatter.precise(0.1), "0.10×")
    }

    @MainActor
    func testViewModelSnapsSpeed() {
        let viewModel = PracticePlayerViewModel(assetIdentifier: "none")
        viewModel.setSpeed(0.349_999)
        XCTAssertEqual(viewModel.speed, 0.35)
        viewModel.setSpeed(5)
        XCTAssertEqual(viewModel.speed, 2)
    }
}
