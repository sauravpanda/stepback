@testable import StepBack
import SwiftUI
import XCTest

/// The first `Canvas` an app draws compiles a Metal shader on the main
/// thread. Behind the Listen scrubber that froze the player for up to two
/// minutes, so the player must stay on ordinary Core Animation layers.
@MainActor
final class EnergyStripRenderingTests: XCTestCase {

    func testScrubberWithStripUsesNoMetalBackedLayer() {
        let profile = EnergyProfile(
            energy: (0..<60).map { Float($0 % 7) / 6 },
            change: (0..<60).map { $0 % 16 == 0 ? 1 : 0.2 }
        )
        let bare = layers(of: scrubber(nil))
        let withStrip = layers(of: scrubber(profile))
        XCTAssertGreaterThan(withStrip.count, bare.count, "The strip was never drawn, so this proves nothing")
        XCTAssertEqual(withStrip.filter(isMetalBacked), [])
    }

    func testCountLaneUsesNoMetalBackedLayer() {
        let bare = layers(of: lane([]))
        let withMarks = layers(of: lane([0, 0.5, 1, 1.5, 2]))
        XCTAssertGreaterThan(withMarks.count, bare.count, "No marks were drawn, so this proves nothing")
        XCTAssertEqual(withMarks.filter(isMetalBacked), [])
    }

    private func lane(_ beatTimes: [Double]) -> some View {
        CountLane(
            beatTimes: beatTimes, anchorIndex: 0, countLength: 8,
            subdivision: .sixteenth, isRevealed: true, time: 0.4
        )
        .frame(width: 320)
    }

    private func scrubber(_ profile: EnergyProfile?) -> some View {
        PlayerScrubber(
            currentTime: 3,
            duration: 30,
            loopStart: nil,
            loopEnd: nil,
            beatTimes: [1, 2, 3, 4],
            downbeatIndices: [0],
            height: 48,
            energyProfile: profile,
            onSeek: { _ in }
        )
        .frame(width: 320)
    }

    private func isMetalBacked(_ name: String) -> Bool {
        // SwiftUI hosts a `Canvas` in a private "…RenderBoxLayer".
        name.contains("RenderBox") || name.contains("Metal")
    }

    /// Class names of every layer once `view` has been put on screen.
    private func layers(of view: some View) -> [String] {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 393, height: 200))
        window.rootViewController = UIHostingController(rootView: view)
        window.isHidden = false
        window.layoutIfNeeded()
        CATransaction.flush()
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        defer { window.isHidden = true }
        return names(under: window.layer)
    }

    private func names(under layer: CALayer) -> [String] {
        [NSStringFromClass(type(of: layer))] + (layer.sublayers ?? []).flatMap(names)
    }
}
