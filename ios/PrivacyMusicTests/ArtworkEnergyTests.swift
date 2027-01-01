import XCTest
import UIKit
import AVFoundation
@testable import PrivacyMusic

final class ArtworkEnergyTests: XCTestCase {
    func testSquareArtworkControlCenterAndThumbnail() async throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: CGSize(width: 1920, height: 1080), format: format).image {
            UIColor.black.setFill()
            $0.fill(CGRect(x: 0, y: 0, width: 1920, height: 1080))
            UIColor.red.setFill()
            $0.fill(CGRect(x: 420, y: 0, width: 1080, height: 1080))
        }
        let pixels = try XCTUnwrap(image.cgImage)
        let crop = try XCTUnwrap(CoverMemory.square(pixels))
        XCTAssertEqual(crop.width, 1080)
        XCTAssertEqual(crop.height, 1080)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: file) }
        try XCTUnwrap(image.pngData()).write(to: file)
        let key = "art:" + file.path
        async let panel = CoverMemory.picture(key, local: file, side: 1080)
        async let controls = CoverMemory.picture(key, local: file, side: 1080)
        let (a, b) = await (panel, controls)
        let fullSize = try XCTUnwrap(a)
        XCTAssertTrue(fullSize === b)
        XCTAssertEqual(fullSize.size, CGSize(width: 1080, height: 1080))
        let thumbnail = try XCTUnwrap(CoverMemory.decode(file, side: 120))
        XCTAssertEqual(thumbnail.size.width, thumbnail.size.height)
        XCTAssertLessThanOrEqual(thumbnail.size.width, 120)
        XCTAssertGreaterThan(thumbnail.size.width, 100)
    }

    func testSmallCoverOnDiskIsReadInTheSameFrame() throws {
        let url = "https://lh3.googleusercontent.com/\(UUID().uuidString)=w120-h120-l90-rj"
        XCTAssertNil(CoverMemory.now(url, key: url))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: CGSize(width: 120, height: 120), format: format).image {
            UIColor.red.setFill()
            $0.fill(CGRect(x: 0, y: 0, width: 120, height: 120))
        }
        let file = ImageCache.file(for: url)
        defer { try? FileManager.default.removeItem(at: file) }
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try XCTUnwrap(image.jpegData(compressionQuality: 0.8)).write(to: file)
        XCTAssertNil(CoverMemory.now(url, key: url, memoryOnly: true))
        XCTAssertNotNil(CoverMemory.now(url, key: url))
        XCTAssertNotNil(CoverMemory.now(url, key: url, memoryOnly: true))
        XCTAssertNotNil(CoverMemory.hit(url))
    }

    func testLetterboxRequiresVisibleContentAndTwoBlackBars() throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        for bars in [true, false] {
            let image = UIGraphicsImageRenderer(size: CGSize(width: 480, height: 360), format: format).image {
                UIColor.black.setFill()
                $0.fill(CGRect(x: 0, y: 0, width: 480, height: 360))
                UIColor.white.setFill()
                $0.fill(CGRect(x: 0, y: 45, width: 480, height: bars ? 270 : 315))
            }
            let crop = try XCTUnwrap(CoverMemory.square(try XCTUnwrap(image.cgImage)))
            XCTAssertEqual(crop.width, bars ? 270 : 360)
            XCTAssertEqual(crop.width, crop.height)
        }
    }

    @MainActor
    func testFlatEQSkipsAudioProcessor() throws {
        let defaults = UserDefaults.standard
        let original = defaults.object(forKey: "eq")
        defer { defaults.set(original, forKey: "eq") }
        let item = AVPlayerItem(url: try XCTUnwrap(Track.testTone.fileURL))
        for enabled in [false, true] {
            var flat = Equalizer.State()
            flat.on = enabled
            defaults.set(try JSONEncoder().encode(flat), forKey: "eq")
            let equalizer = Equalizer()
            item.audioMix = AVMutableAudioMix()
            equalizer.bind(item)
            XCTAssertNil(item.audioMix)
        }
    }

    func testHeatShedsWorkBeforeSeriousPressure() {
        XCTAssertFalse(PhonePolicy.limited(state: .nominal, forced: false, low: false))
        for state in [ProcessInfo.ThermalState.fair, .serious, .critical] {
            XCTAssertTrue(PhonePolicy.limited(state: state, forced: false, low: false))
        }
        XCTAssertTrue(PhonePolicy.limited(state: .nominal, forced: true, low: false))
        XCTAssertTrue(PhonePolicy.limited(state: .nominal, forced: false, low: true))
    }

    func testBufferAheadIgnoresLowPowerButNotHeatOrEco() {
        XCTAssertTrue(PhonePolicy.bufferAllowed(base: true, eco: false, state: .nominal))
        XCTAssertTrue(PhonePolicy.bufferAllowed(base: true, eco: false, state: .fair))
        XCTAssertFalse(PhonePolicy.bufferAllowed(base: true, eco: true, state: .nominal))
        XCTAssertFalse(PhonePolicy.bufferAllowed(base: true, eco: false, state: .serious))
        XCTAssertFalse(PhonePolicy.bufferAllowed(base: false, eco: false, state: .nominal))
        // The queue's next song is held ready on a hot phone too, or it begins with silence.
        XCTAssertTrue(PhonePolicy.canHoldNext(WorkState(thermal: .serious)))
        XCTAssertFalse(PhonePolicy.canHoldNext(WorkState(thermal: .critical)))
        XCTAssertFalse(PhonePolicy.canHoldNext(WorkState(eco: true)))
        XCTAssertFalse(PhonePolicy.canHoldNext(WorkState(dataSaving: true)))
        // A network that turned limited does not throw away what is already fetched, only what is not.
        for state in [WorkState(constrained: true), WorkState(dataSaving: true), WorkState(thermal: .serious)] {
            XCTAssertTrue(PhonePolicy.keepsNext(state, fetched: true))
        }
        XCTAssertFalse(PhonePolicy.keepsNext(WorkState(constrained: true), fetched: false))
        for state in [WorkState(eco: true), WorkState(resolveOff: true), WorkState(thermal: .critical)] {
            XCTAssertFalse(PhonePolicy.keepsNext(state, fetched: true))
        }
    }

    func testAFifthPictureWaitsForOneOfFour() async throws {
        let lane = ArtworkLane(limit: 4)
        for _ in 0..<4 {
            let in1 = await lane.enter()
            XCTAssertTrue(in1)
        }
        let fifth = Task { await lane.enter() }
        let dropped = Task { await lane.enter() }
        for _ in 0..<100 {
            if await lane.queued == 2 { break }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        dropped.cancel()
        let left = await dropped.value
        XCTAssertFalse(left)
        await lane.exit()
        let turn = await fifth.value
        XCTAssertTrue(turn)
        let busy = await lane.busy
        XCTAssertEqual(busy, 4)
    }

    func testAPictureThatIsNotThereIsNotAskedAgainForADay() async {
        let cache = ImageCache()
        let url = "https://i.ytimg.com/vi/x/maxresdefault.jpg"
        let now = Date(timeIntervalSince1970: 1_000_000)
        await cache.markMissing(url, now: now)
        let soon = await cache.isMissing(url, now: now.addingTimeInterval(23 * 3600))
        XCTAssertTrue(soon)
        let later = await cache.isMissing(url, now: now.addingTimeInterval(25 * 3600))
        XCTAssertFalse(later)
    }
}
