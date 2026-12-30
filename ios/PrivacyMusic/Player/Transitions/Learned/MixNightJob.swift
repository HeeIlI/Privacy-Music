import BackgroundTasks

/// The warm-up of the mixer's models on the charger, when iOS gives the app a turn in the background (usually at
/// night). She listens all day with the screen locked, so the app's own pause on the charger almost never comes.
enum MixNightJob {
    /// Also in project.yml, BGTaskSchedulerPermittedIdentifiers.
    static let identifier = "app.privacymusic.models"

    /// Before the launch is over.
    static func register() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: nil) { task in
            task.expirationHandler = { MixModels.stopWarm("expired") }
            Task { @MainActor in run(task) }
        }
    }

    /// On every step into the background, while there is something to warm up.
    @MainActor static func schedule() {
        guard MixModels.warmNeeded() else { return }
        let request = BGProcessingTaskRequest(identifier: identifier)
        request.requiresExternalPower = true
        request.requiresNetworkConnectivity = false
        // Refused in the simulator, or with background work switched off: the button is left.
        try? BGTaskScheduler.shared.submit(request)
    }

    @MainActor private static func run(_ task: BGTask) {
        MixModels.startNight { finished in
            task.setTaskCompleted(success: finished)
            // Cut short, or music playing: asked for again.
            if !finished { Task { @MainActor in schedule() } }
        }
    }
}
