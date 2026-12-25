import Foundation

/// Everything the mix planner knows about one whole song. Times are seconds of the file.
struct TrackMap: Codable, Sendable, Equatable {
    /// Bumped with every change of the analysis: older maps are computed again.
    static let version = 5
    var version = TrackMap.version
    var duration: Double
    /// The first and last moment louder than −50 dB (50 ms blocks).
    var firstSound: Double
    var lastSound: Double
    var beats: [Double]
    /// The index in `beats` of the first downbeat (0…3).
    var downbeatPhase: Int
    var bpm: Double
    var beatConfidence: Float
    var downbeatConfidence: Float
    /// Bar indices where a phrase begins.
    var phraseStarts: [Int]
    var sections: [Section]
    var bars: [Bar]
    /// Integrated loudness, decibels (K-weighted).
    var loudness: Float
    /// 0…11 major C…B, 12…23 minor; nil = not sure.
    var key: Int?
    var vocalsKnown: Bool
    var endsWithFade: Bool
    /// Beats a minute over the first and the last 32 beats; 0 = not measured, `bpm` stands for it.
    var tempoIn = 0.0
    var tempoOut = 0.0

    /// The key of the first and of the last 32 bars; nil = not sure or not measured, `key` stands for it.
    var keyIn: Int? = nil
    var keyOut: Int? = nil

    /// "model" = Beat This and Open-Unmix, "dsp" = the old analysis.
    var source = "dsp"
    /// Voice level of each bar, dB against the song's own voice level (0 = as loud as its singing): the first bars
    /// (of the first 120 s) and the last ones (of the last 90 s). Empty when unknown.
    var voiceHead: [Float] = []
    var voiceTail: [Float] = []
    /// The index in `bars` of the first bar of `voiceTail`.
    var tailFirstBar = 0
    /// Bar loudness of the whole mix in the first bars, dB, and the song's median bar loudness without its ends.
    var levelHead: [Float] = []
    var bodyLevel: Float = 0
    /// Per bar of the head and of the tail: 12 unnormalised pitch-class sums (C…B) of the music without the voice.
    var chromaHead: [[Float]] = []
    var chromaTail: [[Float]] = []
    /// Per bar of the tail: the quietest half second of the music without the voice, dB (finds stops).
    var musicLowTail: [Float] = []
    /// How much of the music leaks into the separated voice, dB against the singing; −60 = not heard or not measured.
    var voiceBleed: Float = -60

    /// The tempo where a song is mixed into, and where it is left.
    var entryTempo: Double { tempoIn > 0 ? tempoIn : bpm }
    var exitTempo: Double { tempoOut > 0 ? tempoOut : bpm }

    struct Bar: Codable, Sendable, Equatable {
        /// The downbeat.
        var start: Double
        var energy: Float
        /// Level under 150 Hz, decibels.
        var bass: Float
        /// 0…1 that someone sings; −1 = unknown.
        var vocal: Float
    }

    struct Section: Codable, Sendable, Equatable {
        enum Kind: String, Codable, Sendable { case intro, body, chorus, breakdown, outro }
        var firstBar: Int
        var barCount: Int
        var kind: Kind
    }

    var barTimes: [Double] { bars.map(\.start) }
}
