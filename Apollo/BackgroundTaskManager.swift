import Foundation
import BackgroundTasks

enum BackgroundTasksConfig {
    static let refreshIdentifier = "com.github.joeyg.apollo.refresh"
}

final class BackgroundTaskManager: @unchecked Sendable {
    static let shared = BackgroundTaskManager()
    private init() {}

    func registerTasks() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: BackgroundTasksConfig.refreshIdentifier, using: nil) { task in
            guard let appRefreshTask = task as? BGAppRefreshTask else {
                task.setTaskCompleted(success: false)
                return
            }
            self.handleAppRefresh(task: appRefreshTask)
        }
    }

    func scheduleAppRefresh(earliest secondsFromNow: TimeInterval = 15 * 60) {
        let request = BGAppRefreshTaskRequest(identifier: BackgroundTasksConfig.refreshIdentifier)
        request.earliestBeginDate = Date(timeIntervalSinceNow: secondsFromNow)
        do {
            try BGTaskScheduler.shared.submit(request)
        } catch {
            #if DEBUG
            print("Could not schedule app refresh: \(error)")
            #endif
        }
    }

    private func handleAppRefresh(task: BGAppRefreshTask) {
        scheduleAppRefresh()

        let syncTask = Task { @MainActor in
            let succeeded = await LogStore.shared.syncPendingEvents()
            task.setTaskCompleted(success: succeeded)
        }

        task.expirationHandler = {
            syncTask.cancel()
        }
    }
}
