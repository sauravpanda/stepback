import SwiftUI
import UIKit
import XCTest

@testable import StepBack

@MainActor
final class PushedScreenTests: XCTestCase {

    private var window: UIWindow?

    override func tearDown() {
        window?.isHidden = true
        window = nil
        super.tearDown()
    }

    /// Opening a clip after a cold launch froze because the player redrew
    /// each time the navigation stack handed it back unchanged. SwiftUI only
    /// gets this wrong the first time it meets a large type, so nothing else
    /// here may show a `PlayerSizedView`.
    func testHandingBackTheSameScreenDoesNotRedrawIt() {
        let draws = DrawCounter()
        let clip = DanceClip(title: "a", assetIdentifier: "a")
        let screen = PushedScreen {
            PlayerSizedView(draws: draws, player: PracticeView(clip: clip))
        }
        let host = show(screen)
        let first = draws.count
        XCTAssertGreaterThan(first, 0)

        for _ in 0..<5 { hand(screen, to: host) }

        XCTAssertEqual(draws.count, first)
    }

    func testANewScreenStillUpdates() {
        let draws = DrawCounter()
        let host = show(PushedScreen { TitleView(draws: draws, title: "a") })
        XCTAssertEqual(draws.lastTitle, "a")

        hand(PushedScreen { TitleView(draws: draws, title: "b") }, to: host)

        XCTAssertEqual(draws.lastTitle, "b")
    }

    // MARK: - Helpers

    private func show<Content: View>(_ view: Content) -> UIHostingController<Content> {
        let host = UIHostingController(rootView: view)
        // Nothing draws outside a window.
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.rootViewController = host
        window.isHidden = false
        self.window = window
        settle(host)
        return host
    }

    private func hand<Content: View>(_ view: Content, to host: UIHostingController<Content>) {
        host.rootView = view
        settle(host)
    }

    private func settle(_ host: UIViewController) {
        host.view.setNeedsLayout()
        host.view.layoutIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
    }
}

private final class DrawCounter {
    var count = 0
    var lastTitle = ""
}

private struct TitleView: View {
    let draws: DrawCounter
    let title: String

    var body: some View {
        draws.lastTitle = title
        return Text(title)
    }
}

/// Counts its redraws, and is as slow to learn to compare as the real
/// player because it carries one. The player itself is never shown.
private struct PlayerSizedView: View {
    let draws: DrawCounter
    let player: PracticeView

    var body: some View {
        draws.count += 1
        return Text("Player")
    }
}
