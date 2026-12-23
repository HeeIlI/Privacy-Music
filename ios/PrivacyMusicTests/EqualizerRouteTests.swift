import AVFoundation
import XCTest
@testable import PrivacyMusic

@MainActor
final class EqualizerRouteTests: XCTestCase {
    private var suite = ""
    private var defaults = UserDefaults.standard
    private var route = (key: "speaker", name: "Speaker")

    override func setUp() async throws {
        suite = "test.eq." + UUID().uuidString
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    }

    override func tearDown() async throws { defaults.removePersistentDomain(forName: suite) }

    private func equalizer() -> Equalizer {
        Equalizer(defaults: defaults, currentRoute: { self.route })
    }

    func testSettingsSavedBeforeOutputsStillDecode() throws {
        let old = #"{"on":true,"gains":[1,0,0,0,0,0,0,0,0,0],"songs":{},"presets":[]}"#
        let state = try JSONDecoder().decode(Equalizer.State.self, from: Data(old.utf8))
        XCTAssertTrue(state.on)
        XCTAssertNil(state.perRoute)
        XCTAssertNil(state.routes)
    }

    func testEachOutputKeepsItsOwnSetting() {
        let eq = equalizer()
        let bass: [Float] = [6, 5, 4, 2, 0, 0, 0, 0, 0, 0]
        eq.setGains(bass)
        eq.setPerRoute(true)
        XCTAssertEqual(eq.effectiveGains, bass, "the current output goes on sounding the same")
        route = (key: "bt:Buds", name: "Buds")
        eq.routeChanged()
        XCTAssertNil(eq.effectiveGains, "a new output starts switched off")
        eq.setGains(Equalizer.flat)
        route = (key: "speaker", name: "Speaker")
        eq.routeChanged()
        XCTAssertEqual(eq.effectiveGains, bass)
    }

    func testOneSettingEverywhereBehavesAsBefore() {
        let eq = equalizer()
        eq.setGains([3, 0, 0, 0, 0, 0, 0, 0, 0, 0])
        route = (key: "car", name: "Car")
        eq.routeChanged()
        XCTAssertEqual(eq.effectiveGains?.first, 3)
        eq.setOn(false)
        XCTAssertNil(eq.effectiveGains)
    }

    func testRouteKeys() {
        XCTAssertEqual(RouteKey.from(.builtInSpeaker, name: "").key, "speaker")
        XCTAssertEqual(RouteKey.from(.bluetoothA2DP, name: "AirPods Pro").key, "bt:AirPods Pro")
        XCTAssertEqual(RouteKey.from(.headphones, name: "").key, "wired")
        XCTAssertEqual(RouteKey.from(.carAudio, name: "").key, "car")
    }

    func testPreparedNextSongDoesNotMakeThePlayerWaitAgain() async {
        let eq = equalizer()
        eq.setGains([6, 0, 0, 0, 0, 0, 0, 0, 0, 0])
        let item = AVPlayerItem(url: URL(fileURLWithPath: "/dev/null"))
        eq.prepare(item, song: "next")
        // /dev/null has no audio track: the pending installation is handed over instead of starting a second one.
        let pending = eq.bind(item, song: "next")
        XCTAssertNotNil(pending)
        await pending?.value
    }
}

final class EqualizerCurveTests: XCTestCase {
    func testFingerHeightToGain() {
        XCTAssertEqual(EqualizerCurve.gain(at: 0, height: 180), 12)
        XCTAssertEqual(EqualizerCurve.gain(at: 90, height: 180), 0)
        XCTAssertEqual(EqualizerCurve.gain(at: 400, height: 180), -12)
    }
}
