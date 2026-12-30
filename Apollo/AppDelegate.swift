import UIKit
import UserNotifications
import BackgroundTasks

class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        BackgroundTaskManager.shared.registerTasks()
        BackgroundTaskManager.shared.scheduleAppRefresh()

        UNUserNotificationCenter.current().delegate = self
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .badge, .sound]) { _, error in
            if let error {
                #if DEBUG
                print("Notification authorization error: \(error)")
                #endif
            }
        }
        application.registerForRemoteNotifications()
        return true
    }

    // Called for silent push (content-available: 1)
    func application(
        _ application: UIApplication,
        didReceiveRemoteNotification userInfo: [AnyHashable: Any],
        fetchCompletionHandler completionHandler: @escaping (UIBackgroundFetchResult) -> Void
    ) {
        Task { @MainActor in
            let hadPending = LogStore.shared.pendingCount > 0
            let succeeded = await LogStore.shared.syncPendingEvents()
            if !succeeded {
                completionHandler(.failed)
            } else {
                completionHandler(hadPending ? .newData : .noData)
            }
        }
    }
}
