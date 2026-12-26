import XCTest
@testable import PrivacyMusic

/// 26.12 build 1375: a defaults observer (SwiftUI's @AppStorage) ran inside AlbumBook.learn while the book's lock
/// was held, and waited for the main thread, which was waiting for that lock in a view body.
final class AlbumBookDeadlockTests: XCTestCase {
    func testObserverMayWaitForAReaderWhileTheBookLearns() {
        let suite = "AlbumBookDeadlock.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let book = AlbumBook(defaults: defaults)
        var song = Song(id: "a1", title: "A")
        song.album = NameRef(name: "Album", id: "MPREb_x")
        let track = song.track
        final class Waits: @unchecked Sendable { var results: [DispatchTimeoutResult] = [] }
        let waits = Waits()
        let token = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification,
                                                           object: defaults, queue: nil) { _ in
            // Like SwiftUI: the observer cannot go on until the "main thread" has read the book.
            let done = DispatchSemaphore(value: 0)
            DispatchQueue.global().async {
                _ = book.keys(for: track)            // the view body's read
                done.signal()
            }
            waits.results.append(done.wait(timeout: .now() + 2))
        }
        defer { NotificationCenter.default.removeObserver(token) }
        book.learn([song])
        book.learnOrder(albumID: "MPREb_x", ids: ["a1", "a2"])
        book.flush()
        XCTAssertFalse(waits.results.isEmpty)
        XCTAssertTrue(waits.results.allSatisfy { $0 == .success }, "a reader waited while defaults were written")
    }
}
