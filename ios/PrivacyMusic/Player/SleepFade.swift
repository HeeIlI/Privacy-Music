import Foundation

/// The sleep timer's soft end (0.7.3, N4): the volume runs from 1 to 0 along a quarter of a cosine.
enum SleepFade {
    static let key = "phone.sleep.fade"
    static var enabled: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }
    /// Seconds before the timer ends, and before the song ends for «until the end of the song».
    static let timer = 30.0
    static let song = 10.0

    static func scale(remaining: Double, window: Double) -> Float {
        guard window > 0, remaining < window else { return 1 }
        let done = 1 - max(0, remaining) / window
        return Float(max(0, cos(done * .pi / 2)))
    }
}
