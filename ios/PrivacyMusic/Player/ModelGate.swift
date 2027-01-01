import Foundation

/// One heavy Core ML job at a time: the words' model and the mixer's networks would heat the phone together and
/// hold their working memory at once. First come, first served; the words give the gate back after every line, so
/// the mixer, which has a song's end to meet, never waits longer than that.
actor ModelGate {
    static let shared = ModelGate()
    private var taken = false
    /// The file whose work is inside, for the report and a red test.
    private(set) var holder: String?
    private var waiting: [(who: String, turn: CheckedContinuation<Void, Never>)] = []

    /// Every `enter` must be followed by one `leave`.
    func enter(_ who: String = #fileID) async {
        if !taken {
            taken = true
            holder = who
            return
        }
        let began = Date(), before = holder ?? "-"
        await withCheckedContinuation { waiting.append((who, $0)) }
        let waited = Date().timeIntervalSince(began)
        if waited >= 5 { Diag.log("modelGate", ["who": who, "behind": before, "ms": "\(Int(waited * 1000))"]) }
    }

    func leave() {
        guard !waiting.isEmpty else {
            taken = false
            holder = nil
            return
        }
        let next = waiting.removeFirst()
        holder = next.who
        next.turn.resume()
    }
}
