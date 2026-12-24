import SwiftUI

extension View {
    /// Diagnostics: a hitch window as a long list starts to move (iOS 18 and later).
    @ViewBuilder func diagScroll() -> some View {
        #if PM_DIAGNOSTICS
        if #available(iOS 18.0, *) {
            onScrollPhaseChange { old, new in
                if old == .idle && new != .idle { DiagHitch.shared.watch("scroll") }
            }
        } else {
            self
        }
        #else
        self
        #endif
    }
}
