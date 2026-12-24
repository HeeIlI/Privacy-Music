import AVFoundation
import XCTest
@testable import PrivacyMusic

/// A probe and not a check (needs the network; run by the workflow's "live" input): what does AVPlayer ask for
/// before a streamed song is ready, and how long does ColdFetch take for the same song? Prints COLDPROBE lines.
/// The runner's network is fast, so read the request counts and byte shares, not the milliseconds.
extension YouTubeMusicLiveTests {
    /// Serves the asset from the real address and writes down every range AVPlayer asks for.
    private final class ColdRecorder: NSObject, AVAssetResourceLoaderDelegate, @unchecked Sendable {
        let url: URL
        let total: Int
        let queue = DispatchQueue(label: "coldprobe")
        private let lock = NSLock()
        private var tasks: [ObjectIdentifier: Task<Void, Never>] = [:]
        private var asked: [String] = []
        private var served = 0

        init(url: URL, total: Int) { self.url = url; self.total = total }

        var summary: (requests: Int, served: Int, first: String) {
            lock.lock(); defer { lock.unlock() }
            return (asked.count, served, asked.prefix(12).joined(separator: " "))
        }

        func stop() {
            lock.lock(); defer { lock.unlock() }
            tasks.values.forEach { $0.cancel() }
            tasks = [:]
        }

        func resourceLoader(_ resourceLoader: AVAssetResourceLoader,
                            shouldWaitForLoadingOfRequestedResource request: AVAssetResourceLoadingRequest) -> Bool {
            if let info = request.contentInformationRequest {
                info.contentType = AVFileType.mp4.rawValue
                info.contentLength = Int64(total)
                info.isByteRangeAccessSupported = true
            }
            guard let data = request.dataRequest else { request.finishLoading(); return true }
            let start = Int(data.requestedOffset)
            let end = data.requestsAllDataToEndOfResource ? total : min(total, start + data.requestedLength)
            lock.lock()
            asked.append("\(start)+\(end - start)")
            tasks[ObjectIdentifier(request)] = Task { [weak self] in
                var offset = start
                do {
                    while offset < end, !Task.isCancelled {
                        guard let self else { return }
                        var media = URLRequest(url: self.url, timeoutInterval: 10)
                        for (k, v) in StreamResolver.mediaHeaders(for: self.url) { media.setValue(v, forHTTPHeaderField: k) }
                        media.setValue("bytes=\(offset)-\(min(end, offset + 262_144) - 1)", forHTTPHeaderField: "Range")
                        let (chunk, _) = try await Net.response(media, for: .media)
                        if Task.isCancelled || chunk.isEmpty { return }
                        data.respond(with: chunk)
                        offset += chunk.count
                        self.add(chunk.count)
                    }
                    if !Task.isCancelled { request.finishLoading() }
                } catch {
                    if !Task.isCancelled { request.finishLoading(with: error) }
                }
            }
            lock.unlock()
            return true
        }

        func resourceLoader(_ resourceLoader: AVAssetResourceLoader, didCancel request: AVAssetResourceLoadingRequest) {
            lock.lock(); defer { lock.unlock() }
            tasks.removeValue(forKey: ObjectIdentifier(request))?.cancel()
        }

        private func add(_ count: Int) {
            lock.lock(); defer { lock.unlock() }
            served += count
        }
    }

    /// Milliseconds until the item is ready; nil after 60 s or a failure.
    @MainActor fileprivate func untilReady(_ item: AVPlayerItem) async throws -> Int? {
        let started = ProcessInfo.processInfo.systemUptime
        let player = AVPlayer(playerItem: item)
        player.isMuted = true
        defer { player.replaceCurrentItem(with: nil) }
        while ProcessInfo.processInfo.systemUptime - started < 60 {
            if item.status == .readyToPlay { return Int((ProcessInfo.processInfo.systemUptime - started) * 1000) }
            if item.status == .failed { print("COLDPROBE failed: \(item.error?.localizedDescription ?? "?")"); return nil }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        return nil
    }

    @MainActor func testLiveColdStartProbe() async throws {
        do { _ = try await Net.data(URLRequest(url: URL(string: "https://music.youtube.com/")!)) }
        catch { throw XCTSkip("no network: \(error.localizedDescription)") }
        for query in ["Queen We Will Rock You", "Rick Astley Never Gonna Give You Up", "The Weeknd Blinding Lights",
                      "Queen Bohemian Rhapsody", "Led Zeppelin Stairway to Heaven"] {
            do {
                guard let song = try await YTMusic.shared.search(query).flatMap(\.items).compactMap(\.song).first else {
                    print("COLDPROBE \(query): not found"); continue
                }
                // The first song is asked in the old order (TV first); after its window is seen, visionOS goes first.
                let asked = ProcessInfo.processInfo.systemUptime
                let source = try await StreamResolver.shared.stream(for: song.id, urgent: true)
                let resolveMs = Int((ProcessInfo.processInfo.systemUptime - asked) * 1000)
                let fetched = try await ColdFetch.fetch(source.url, id: song.id, energySaving: false)
                defer { try? FileManager.default.removeItem(at: fetched.file) }
                let fromFile = try await untilReady(AVPlayerItem(url: fetched.file))

                let headers = StreamResolver.mediaHeaders(for: source.url)
                let asset = headers.isEmpty ? AVURLAsset(url: source.url)
                    : AVURLAsset(url: source.url, options: ["AVURLAssetHTTPHeaderFieldsKey": headers])
                let item = AVPlayerItem(asset: asset)
                let fromStream = try await untilReady(item)
                let logged = item.accessLog()?.events.count ?? 0

                let recorder = ColdRecorder(url: source.url, total: fetched.bytes)
                defer { recorder.stop() }
                let recorded = AVURLAsset(url: try XCTUnwrap(URL(string: "coldprobe://song/audio.m4a")))
                recorded.resourceLoader.setDelegate(recorder, queue: recorder.queue)
                let ready = try await untilReady(AVPlayerItem(asset: recorded))
                let seen = recorder.summary
                print("COLDPROBE \(query) seconds=\(source.duration ?? 0) bytes=\(fetched.bytes) resolveMs=\(resolveMs) "
                      + "client=\(StreamResolver.issuer(of: source.url) ?? "?") "
                      + "coldFetchMs=\(fetched.ms) fileReadyMs=\(fromFile ?? -1) streamReadyMs=\(fromStream ?? -1) "
                      + "accessLogEvents=\(logged)")
                print("COLDPROBE \(query) loader readyMs=\(ready ?? -1) requests=\(seen.requests) "
                      + "servedBeforeReady=\(seen.served) ranges=\(seen.first)")
            } catch {
                print("COLDPROBE \(query): \(error)")
            }
        }
        // A bot check answered to the runner slows the shared resolver's background lane: not for the next tests.
        await StreamResolver.shared.clear()
    }
}

/// Does the head of a real YouTube file open (PLAN-ios-073-instantstart step 9)? Prints INSTANTPROBE lines; a
/// "format" error on a real file means the instant start never happens on the phone.
extension YouTubeMusicLiveTests {
    @MainActor func testInstantProbe() async throws {
        do { _ = try await Net.data(URLRequest(url: URL(string: "https://music.youtube.com/")!)) }
        catch { throw XCTSkip("no network: \(error.localizedDescription)") }
        for query in ["Rick Astley Never Gonna Give You Up", "Queen We Will Rock You", "The Weeknd Blinding Lights",
                      "Queen Bohemian Rhapsody", "Led Zeppelin Stairway to Heaven"] {
            do {
                guard let song = try await YTMusic.shared.search(query).flatMap(\.items).compactMap(\.song).first else {
                    print("INSTANTPROBE \(query): not found"); continue
                }
                let source = try await StreamResolver.shared.stream(for: song.id, urgent: true)
                let head = try await InstantFetch.head(source, id: song.id)
                defer { try? FileManager.default.removeItem(at: head.dir) }
                let seconds = try await AVURLAsset(url: head.file).load(.duration).seconds
                let item = AVPlayerItem(url: head.file)
                let ready = try await untilReady(item)
                print("INSTANTPROBE \(query) headBytes=\(head.data.count) total=\(head.total) headMs=\(head.ms) "
                      + "seconds=\(head.seconds) assetSeconds=\(seconds) readyMs=\(ready ?? -1) "
                      + "indexEnd=\(source.indexEnd ?? -1) bitrate=\(source.bitrate ?? -1)")
            } catch {
                print("INSTANTPROBE \(query): \(error)")
            }
        }
        await StreamResolver.shared.clear()
    }
}
