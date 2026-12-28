@testable import StepBack
import XCTest

@MainActor
final class TVDisplaySettingsTests: XCTestCase {

    private var suiteName = ""
    private var defaults = UserDefaults.standard

    override func setUp() {
        super.setUp()
        suiteName = "TVDisplaySettingsTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName) ?? .standard
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        super.tearDown()
    }

    func testFreshInstallDefaultsToFitUnmirroredWithOverlays() {
        let settings = TVDisplaySettings(defaults: defaults)
        XCTAssertEqual(settings.scaling, .fit)
        XCTAssertFalse(settings.mirrored)
        XCTAssertTrue(settings.showBeats)
        XCTAssertTrue(settings.showPose)
    }

    func testChoicesSurviveARelaunch() {
        let settings = TVDisplaySettings(defaults: defaults)
        settings.scaling = .fill
        settings.mirrored = true
        settings.showBeats = false
        settings.showPose = false

        let relaunched = TVDisplaySettings(defaults: defaults)
        XCTAssertEqual(relaunched.scaling, .fill)
        XCTAssertTrue(relaunched.mirrored)
        XCTAssertFalse(relaunched.showBeats)
        XCTAssertFalse(relaunched.showPose)
    }

    func testUnknownStoredScalingFallsBackToFit() {
        defaults.set("stretch", forKey: SettingsKeys.tvScaling)
        XCTAssertEqual(TVDisplaySettings(defaults: defaults).scaling, .fit)
    }

    func testScalingMapsToTheMatchingAirPlayGravity() {
        XCTAssertEqual(TVDisplayScaling.fit.videoGravity, .resizeAspect)
        XCTAssertEqual(TVDisplayScaling.fill.videoGravity, .resizeAspectFill)
    }
}

final class TVDisplayLayoutTests: XCTestCase {

    private let tv = CGSize(width: 1_920, height: 1_080)
    private let landscape = CGSize(width: 1_920, height: 1_080)
    private let portrait = CGSize(width: 1_080, height: 1_920)

    func testFitPortraitClipPillarboxesOnALandscapeTV() {
        let rect = TVDisplayLayout.pictureRect(videoSize: portrait, in: tv, quarterTurns: 0, scaling: .fit)
        XCTAssertEqual(rect.height, 1_080, accuracy: 1e-9)
        XCTAssertEqual(rect.width, 1_080 * 9 / 16, accuracy: 1e-9)
        XCTAssertEqual(rect.midX, 960, accuracy: 1e-9)
    }

    func testFillPortraitClipCoversTheWholeTV() {
        let rect = TVDisplayLayout.pictureRect(videoSize: portrait, in: tv, quarterTurns: 0, scaling: .fill)
        XCTAssertEqual(rect.width, 1_920, accuracy: 1e-9)
        XCTAssertEqual(rect.height, 1_920 * 16 / 9, accuracy: 1e-9)
        XCTAssertEqual(rect.midY, 540, accuracy: 1e-9, "cropped evenly top and bottom")
        XCTAssertTrue(rect.contains(CGRect(origin: .zero, size: tv)))
    }

    func testMatchingShapeIsTheSameForFitAndFill() {
        let fit = TVDisplayLayout.pictureRect(videoSize: landscape, in: tv, quarterTurns: 0, scaling: .fit)
        let fill = TVDisplayLayout.pictureRect(videoSize: landscape, in: tv, quarterTurns: 0, scaling: .fill)
        XCTAssertEqual(fit, CGRect(origin: .zero, size: tv))
        XCTAssertEqual(fill, fit)
    }

    func testAQuarterTurnUsesTheRotatedShape() {
        let turned = TVDisplayLayout.pictureRect(videoSize: landscape, in: tv, quarterTurns: 1, scaling: .fit)
        let upright = TVDisplayLayout.pictureRect(videoSize: portrait, in: tv, quarterTurns: 0, scaling: .fit)
        XCTAssertEqual(turned, upright)
    }

    func testUnrotatedSizeSwapsOnlyForOddTurns() {
        let picture = CGSize(width: 600, height: 1_080)
        XCTAssertEqual(TVDisplayLayout.unrotatedSize(of: picture, quarterTurns: 0), picture)
        XCTAssertEqual(TVDisplayLayout.unrotatedSize(of: picture, quarterTurns: 2), picture)
        XCTAssertEqual(TVDisplayLayout.unrotatedSize(of: picture, quarterTurns: 1), CGSize(width: 1_080, height: 600))
        XCTAssertEqual(TVDisplayLayout.unrotatedSize(of: picture, quarterTurns: -1), CGSize(width: 1_080, height: 600))
    }

    func testVisibleRectIsThePictureClippedToTheScreen() {
        let fill = TVDisplayLayout.pictureRect(videoSize: portrait, in: tv, quarterTurns: 0, scaling: .fill)
        XCTAssertEqual(TVDisplayLayout.visibleRect(of: fill, in: tv), CGRect(origin: .zero, size: tv))

        let fit = TVDisplayLayout.pictureRect(videoSize: portrait, in: tv, quarterTurns: 0, scaling: .fit)
        XCTAssertEqual(TVDisplayLayout.visibleRect(of: fit, in: tv), fit)
    }

    func testOverlaysGrowOnATVButNeverShrink() {
        XCTAssertEqual(TVDisplayLayout.overlayScale(for: tv), 2.5, accuracy: 1e-9)
        XCTAssertEqual(
            TVDisplayLayout.overlayScale(for: CGSize(width: 640, height: 1_080)), 2, accuracy: 1e-9,
            "a portrait clip's picture is narrow"
        )
        XCTAssertEqual(TVDisplayLayout.overlayScale(for: CGSize(width: 300, height: 200)), 1)
    }

    func testUnknownVideoSizeFillsTheScreen() {
        let rect = TVDisplayLayout.pictureRect(videoSize: .zero, in: tv, quarterTurns: 0, scaling: .fill)
        XCTAssertEqual(rect, CGRect(origin: .zero, size: tv))
    }
}
