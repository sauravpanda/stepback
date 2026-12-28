import AVFoundation
@testable import StepBack
import XCTest

@MainActor
final class ExternalDisplayCenterTests: XCTestCase {

    private var suiteName = ""
    private var settings = TVDisplaySettings.shared
    private var center = ExternalDisplayCenter()

    override func setUp() async throws {
        suiteName = "ExternalDisplayCenterTests-\(UUID().uuidString)"
        settings = TVDisplaySettings(defaults: try XCTUnwrap(UserDefaults(suiteName: suiteName)))
        center = ExternalDisplayCenter(settings: settings)
    }

    override func tearDown() async throws {
        UserDefaults.standard.removePersistentDomain(forName: suiteName)
    }

    func testAScreenCanComeAndGoWhileAClipStaysOpen() {
        let clip = PlaylistPlayer()
        center.show(.playlist(clip))
        XCTAssertFalse(center.isTVConnected)

        center.screenDidConnect()
        XCTAssertTrue(center.hasScreen)
        center.screenDidDisconnect()

        XCTAssertFalse(center.isTVConnected)
        XCTAssertTrue(center.source?.player === clip.player, "plugging back in picks the clip up again")
    }

    func testAnExtraDisconnectDoesNotHideTheNextScreen() {
        center.screenDidDisconnect()
        center.screenDidConnect()
        XCTAssertTrue(center.hasScreen)
    }

    func testSwipingKeepsTheNewClipWhenTheOldScreenLeavesLate() {
        let old = PlaylistPlayer()
        let new = PlaylistPlayer()
        center.show(.playlist(old))
        center.show(.playlist(new))
        center.hide(old.player)
        XCTAssertTrue(center.source?.player === new.player)
    }

    func testLeavingTheClipClearsTheTV() {
        let clip = PlaylistPlayer()
        center.show(.playlist(clip))
        center.airPlayDidChange(true, on: ObjectIdentifier(clip.player))
        XCTAssertTrue(center.isTVConnected)

        center.hide(clip.player)
        XCTAssertNil(center.source)
        XCTAssertFalse(center.isTVConnected)
    }

    func testALateAirPlayChangeFromAClosedClipIsIgnored() {
        let old = PlaylistPlayer()
        let new = PlaylistPlayer()
        center.show(.playlist(old))
        center.show(.playlist(new))
        center.airPlayDidChange(true, on: ObjectIdentifier(old.player))
        XCTAssertFalse(center.isAirPlayingVideo)

        center.hide(new.player)
        center.airPlayDidChange(true, on: ObjectIdentifier(new.player))
        XCTAssertFalse(center.isAirPlayingVideo)
    }

    func testScalingReachesAirPlayForTheOpenAndTheNextClip() {
        let first = PlaylistPlayer()
        center.show(.playlist(first))
        settings.scaling = .fill
        XCTAssertEqual(first.player.externalPlaybackVideoGravity, .resizeAspectFill)

        let second = PlaylistPlayer()
        center.show(.playlist(second))
        XCTAssertEqual(second.player.externalPlaybackVideoGravity, .resizeAspectFill)
    }

    func testTheAppStillLaunchesItsMainWindowThroughSwiftUI() throws {
        let manifest = try XCTUnwrap(
            Bundle.main.object(forInfoDictionaryKey: "UIApplicationSceneManifest") as? [String: Any]
        )
        let scenes = try XCTUnwrap(manifest["UISceneConfigurations"] as? [String: Any])
        XCTAssertNil(scenes["UIWindowSceneSessionRoleApplication"])
        let external = try XCTUnwrap(
            scenes["UIWindowSceneSessionRoleExternalDisplayNonInteractive"] as? [[String: String]]
        )
        let name = try XCTUnwrap(external.first?["UISceneDelegateClassName"])
        XCTAssertNotNil(NSClassFromString(name), "\(name) must exist in the app")
    }
}
