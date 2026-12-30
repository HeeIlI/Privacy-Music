import AVFoundation
import XCTest
@testable import PrivacyMusic

/// PLAN FIX-ios-073-gapless T9: where a record may go to the renderer, and when the renderer is given up.
final class AlbumModeTests: XCTestCase {
    func testOnlyNearOutputs() {
        XCTAssertTrue(AlbumMode.routeOK([.builtInSpeaker]))
        XCTAssertTrue(AlbumMode.routeOK([.headphones]))
        XCTAssertTrue(AlbumMode.routeOK([.bluetoothA2DP]))
        XCTAssertFalse(AlbumMode.routeOK([.airPlay]))
        XCTAssertFalse(AlbumMode.routeOK([.carAudio]))
        XCTAssertFalse(AlbumMode.routeOK([.HDMI]))
        XCTAssertFalse(AlbumMode.routeOK([.usbAudio]))
    }

    func testTwoFailuresInARowSwitchItOff() throws {
        let name = "album.mode.tests"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defaults.removePersistentDomain(forName: name)
        defer { defaults.removePersistentDomain(forName: name) }
        AlbumMode.noteFailure(defaults)
        AlbumMode.noteSuccess(defaults)
        AlbumMode.noteFailure(defaults)
        XCTAssertFalse(AlbumMode.off(defaults))
        AlbumMode.noteFailure(defaults)
        XCTAssertTrue(AlbumMode.off(defaults))
    }
}
