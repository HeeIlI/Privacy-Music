import SwiftUI

/// What the app does when it leaves the screen and when it comes back.
///
/// Control Center, a banner or the app switcher make the scene only inactive: nothing is saved or refreshed for
/// those. Ending an app always goes through the background first.
struct AppPhaseWork {
    enum Job: CaseIterable {
        /// Leaving for the background: everything not yet written is written.
        case save
        /// Back from the background, and at launch: what may have changed meanwhile.
        case refresh
    }

    /// True until the first activation, so that a launch refreshes too.
    private var away = true

    mutating func jobs(for phase: ScenePhase) -> Set<Job> {
        switch phase {
        case .background:
            away = true
            return [.save]
        case .active where away:
            away = false
            return [.refresh]
        default:
            return []
        }
    }
}
