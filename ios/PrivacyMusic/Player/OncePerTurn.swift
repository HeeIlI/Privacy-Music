import Foundation

/// Runs the work once, on the next turn of the main queue, however many times it is asked for within this one.
@MainActor
final class OncePerTurn {
    private var queued = false

    func request(_ work: @escaping @MainActor () -> Void) {
        guard !queued else { return }
        queued = true
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                self.queued = false
                work()
            }
        }
    }
}
