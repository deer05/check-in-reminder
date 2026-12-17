import SwiftUI
import UserNotifications

@main
struct CheckInReminderApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(ReminderStore.shared)
        }
    }
}

final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        ReminderStore.shared.refresh()
        return true
    }

    /// App 在前台时通知到了，也照常弹横幅。
    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list, .sound, .badge])
    }

    /// 通知带了提醒 ID：长按选的按钮作用到正确的那条；
    /// 直接点通知本体，就打开 App 并直达那一条的确认界面。
    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        let store = ReminderStore.shared
        let rawID = response.notification.request.content
            .userInfo[NotificationScheduler.reminderIDUserInfoKey] as? String
        let reminderID = rawID.flatMap(UUID.init(uuidString:))

        switch response.actionIdentifier {
        case NotificationScheduler.notYetActionIdentifier:
            if let reminderID { store.markNotYet(id: reminderID) }
        case NotificationScheduler.doneActionIdentifier:
            if let reminderID { store.markDone(id: reminderID) }
        case UNNotificationDefaultActionIdentifier:
            store.refresh()
            if let reminderID {
                DispatchQueue.main.async { store.reminderToOpen = reminderID }
            }
        default:
            store.refresh()
        }
        completionHandler()
    }
}
