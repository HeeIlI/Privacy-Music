/// One heavy Core ML job at a time: the words' model and the mixer's networks would heat the phone together and
/// hold their working memory at once. First come, first served; the words give the gate back after every line, so
/// the mixer, which has a song's end to meet, never waits longer than that.
actor ModelGate {
    static let shared = ModelGate()
    private var taken = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    /// Every `enter` must be followed by one `leave`.
    func enter() async {
        if !taken {
            taken = true
            return
        }
        await withCheckedContinuation { waiting.append($0) }
    }

    func leave() {
        if waiting.isEmpty { taken = false } else { waiting.removeFirst().resume() }
    }
}
