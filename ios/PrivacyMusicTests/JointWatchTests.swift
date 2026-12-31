import AVFoundation
import XCTest
@testable import PrivacyMusic

/// The count that says from a phone whether the sound really broke at a switch of songs.
final class JointWatchTests: XCTestCase {
    private let rate = 44100.0

    /// One block of 100 ms through the tap's processor: a tone, or nothing at all.
    private func feed(_ processor: MixProcessor, at time: Double, silent: Bool = false) {
        var samples = [Float](repeating: silent ? 0 : 0.2, count: 4410)
        samples.withUnsafeMutableBufferPointer { data in
            var list = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(
                mNumberChannels: 1, mDataByteSize: UInt32(data.count * MemoryLayout<Float>.size),
                mData: UnsafeMutableRawPointer(data.baseAddress)))
            withUnsafeMutablePointer(to: &list) {
                processor.process(UnsafeMutableAudioBufferListPointer($0), frames: data.count, rate: rate,
                                  itemTime: time)
            }
        }
    }

    private func watched() -> MixProcessor {
        let processor = MixProcessor()
        processor.prepare(rate: rate)
        processor.watchGap()
        return processor
    }

    func testPrepareCounterResetsAtWatchAndSurvivesBlocks() {
        let processor = watched()
        XCTAssertEqual(processor.gapReport().prepared, 0)
        processor.prepare(rate: rate)
        feed(processor, at: 1)
        XCTAssertEqual(processor.gapReport().prepared, 1)
        processor.watchGap()
        XCTAssertEqual(processor.gapReport().prepared, 0)
    }

    func testAHoleOfSilenceIsMeasured() {
        let processor = watched()
        for i in 0..<16 { feed(processor, at: Double(i) * 0.1, silent: (5..<11).contains(i)) }
        let heard = processor.gapReport()
        XCTAssertEqual(heard.silentMs, 600, accuracy: 1)
        XCTAssertFalse(heard.rewound)
        XCTAssertEqual(heard.blocks, 16)
    }

    func testContinuousSoundHasNoSilence() {
        let processor = watched()
        for i in 0..<16 { feed(processor, at: Double(i) * 0.1) }
        let heard = processor.gapReport()
        XCTAssertEqual(heard.silentMs, 0)
        XCTAssertFalse(heard.rewound)
    }

    func testSongTimeGoingBackIsSeen() {
        let processor = watched()
        for i in 0..<12 { feed(processor, at: 5 + Double(i) * 0.1) }
        feed(processor, at: 5.2)
        XCTAssertTrue(processor.gapReport().rewound)
    }
}
