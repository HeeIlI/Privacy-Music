/// Stops a download run when YouTube keeps refusing: 3 songs in a row with 403 (after the refresh),
/// or 5 in a row with any error. A success resets it.
struct DownloadBreaker: Equatable {
    private(set) var forbiddenRun = 0
    private(set) var failureRun = 0
    enum Verdict: Equatable { case go, stop }
    mutating func succeeded() { forbiddenRun = 0; failureRun = 0 }
    mutating func failed(forbidden: Bool) -> Verdict {
        failureRun += 1
        forbiddenRun = forbidden ? forbiddenRun + 1 : 0
        return forbiddenRun >= 3 || failureRun >= 5 ? .stop : .go
    }
}
