import BackgroundTasks

/// The mixer's models used to be prepared by a job at night. iOS froze it in the middle of a step, the step went on
/// beside the music two hours later, and iOS closed the app for it (1.01, build 1418). Nothing is prepared off the
/// screen any more. The identifier stays known, because a request of an earlier build may still be waiting: iOS
/// ends an app that does not answer to one.
enum MixNightJob {
    /// Also in project.yml, BGTaskSchedulerPermittedIdentifiers.
    static let identifier = "app.privacymusic.models"

    /// Before the launch is over.
    static func register() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: nil) { $0.setTaskCompleted(success: true) }
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: identifier)
        ModelCost.takeStock()
    }
}
