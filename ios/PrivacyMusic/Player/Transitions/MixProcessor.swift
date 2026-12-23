import AVFoundation
import Foundation

/// Draws a transition's curves into one item's samples. Lives inside that item's audio tap, next to the equalizer.
final class MixProcessor: @unchecked Sendable {
    private let mailbox = NSLock()
    private var pending: MixAutomation?
    private var hasUpdate = false
    private var renderedTime = -1.0

    // Used only by the audio callbacks.
    private var automation: MixAutomation?
    private var gain: Float = 1

    /// nil returns to the untouched sound (within one block of audio).
    func arm(_ automation: MixAutomation?) {
        mailbox.lock()
        defer { mailbox.unlock() }
        pending = automation
        hasUpdate = true
    }

    /// The song time of the last block that went through the tap; -1 before the first.
    var lastRenderedTime: Double {
        mailbox.lock()
        defer { mailbox.unlock() }
        return renderedTime
    }

    /// `itemTime` is nil when the system does not say where the block belongs; the sound is then left as it is.
    func process(_ buffers: UnsafeMutableAudioBufferListPointer, frames: Int, rate: Double, itemTime: Double?) {
        guard frames > 0, rate > 0 else { return }
        if mailbox.try() {
            if hasUpdate {
                automation = pending
                hasUpdate = false
            }
            if let itemTime { renderedTime = itemTime }
            mailbox.unlock()
        }
        var from = gain, to: Float = 1
        if let automation, let itemTime {
            from = automation.params(at: itemTime).gain
            to = automation.params(at: itemTime + Double(frames) / rate).gain
        }
        gain = to
        guard from != 1 || to != 1 else { return }
        let step = (to - from) / Float(frames)
        for buffer in buffers {
            guard let data = buffer.mData else { continue }
            let width = max(1, Int(buffer.mNumberChannels))
            let count = min(frames, Int(buffer.mDataByteSize) / MemoryLayout<Float>.size / width)
            let samples = data.assumingMemoryBound(to: Float.self)
            for frame in 0..<count {
                let value = from + step * Float(frame)
                for channel in 0..<width { samples[frame * width + channel] *= value }
            }
        }
    }
}
