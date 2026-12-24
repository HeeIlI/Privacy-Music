import AVFoundation
import Foundation

func samples(_ asset: AVURLAsset, _ range: CMTimeRange?) async -> Int {
    do {
        guard let track = try await asset.loadTracks(withMediaType: .audio).first else { return -1 }
        let reader = try AVAssetReader(asset: asset)
        let out = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false])
        reader.add(out)
        if let range { reader.timeRange = range }
        guard reader.startReading() else { return -2 }
        var n = 0
        while let b = out.copyNextSampleBuffer() {
            if let block = CMSampleBufferGetDataBuffer(b) { n += CMBlockBufferGetDataLength(block) / 2 }
        }
        return n
    } catch { return -3 }
}

for path in CommandLine.arguments.dropFirst() {
    let url = URL(fileURLWithPath: path)
    for precise in [false, true] {
        let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: precise])
        let duration = (try? await asset.load(.duration).seconds) ?? -1
        let range = try? await asset.loadTracks(withMediaType: .audio).first?.load(.timeRange)
        let all = await samples(asset, nil)
        let part = await samples(asset, CMTimeRange(start: CMTime(seconds: 4.75, preferredTimescale: 48000),
                                                    duration: CMTime(seconds: 0.5, preferredTimescale: 48000)))
        let item = AVPlayerItem(asset: asset)
        var ended = false
        let token = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item,
                                                           queue: nil) { _ in ended = true }
        let player = AVPlayer(playerItem: item)
        player.isMuted = true
        for _ in 0..<100 where item.status != .readyToPlay { try? await Task.sleep(nanoseconds: 50_000_000) }
        let itemDuration = item.duration.seconds
        let sought = await player.seek(to: CMTime(seconds: 5.5, preferredTimescale: 48000),
                                       toleranceBefore: .zero, toleranceAfter: .zero)
        player.play()
        try? await Task.sleep(nanoseconds: 3_000_000_000)
        let why = item.error.map { "\(($0 as NSError).domain) \(($0 as NSError).code) \((($0 as NSError).userInfo[NSUnderlyingErrorKey] as? NSError)?.code ?? 0)" } ?? "-"
        let playable = (try? await asset.load(.isPlayable)) ?? false
        print("PROBE \(url.lastPathComponent) error=\(why) playable=\(playable) precise=\(precise) asset=\(duration) track=\(range?.duration.seconds ?? -1)"
              + " samples=\(all) part=\(part) status=\(item.status.rawValue) item=\(itemDuration) sought=\(sought)"
              + " time=\(player.currentTime().seconds) ended=\(ended)")
        player.pause()
        NotificationCenter.default.removeObserver(token)
    }
}
