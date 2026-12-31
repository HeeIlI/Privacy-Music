#if DEBUG
import Foundation

/// UI tests only (`-uiTestBodyChanges <file>`): SwiftUI writes down which value rebuilt the big screens. The simulator
/// shares the Mac's /tmp, so the test reads the file.
enum BodyChanges {
    static let on = ProcessInfo.processInfo.arguments.contains("-uiTestBodyChanges")

    static func start() {
        let arguments = ProcessInfo.processInfo.arguments
        guard let at = arguments.firstIndex(of: "-uiTestBodyChanges"), at + 1 < arguments.count else { return }
        freopen(arguments[at + 1], "w", stdout)
        setvbuf(stdout, nil, _IOLBF, 0)
    }
}
#endif
