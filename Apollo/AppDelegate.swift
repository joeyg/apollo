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

    func application(
        _ application: UIApplication,
        didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data
    ) {
        let hexToken = deviceToken.map { String(format: "%02x", $0) }.joined()
        UserDefaults.standard.set(hexToken, forKey: "ApolloPendingApnsToken")
        Task { @MainActor in
            await LogStore.shared.uploadPendingApnsTokenIfNeeded()
        }
    }

    // Called for silent push (content-available: 1)
    func application(
        _ application: UIApplication,
        didReceiveRemoteNotification userInfo: [AnyHashable: Any],
        fetchCompletionHandler completionHandler: @escaping (UIBackgroundFetchResult) -> Void
    ) {
        Task { @MainActor in
            let policyUpdated = await LogStore.shared.refreshPolicy()
            let synced = await LogStore.shared.syncPendingEvents()
            if !synced && !policyUpdated {
                completionHandler(.failed)
            } else {
                completionHandler(.newData)
            }
        }
    }
}
