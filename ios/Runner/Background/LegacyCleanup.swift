import ActivityKit
import BackgroundTasks
import Foundation
import UserNotifications

// Retain the original type name and coding keys in Runner only, so the system
// can decode and dismiss courses started by an older version of the app.
@available(iOS 16.1, *)
struct CourseActivity: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        let name: String
        let room: String
        let start: Date
        let end: Date
    }
}

enum LegacyCleanup {
    static func run() {
        let center = UNUserNotificationCenter.current()
        center.removeAllPendingNotificationRequests()
        center.removeAllDeliveredNotifications()

        // An early pickup wake and the periodic refresh shared one identifier.
        // Registration will resubmit the preserved periodic deadline.
        if migrate(.standard) {
            BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: IOSBackground.taskID)
        }
        if #available(iOS 16.1, *) {
            Task {
                for activity in Activity<CourseActivity>.activities {
                    if #available(iOS 16.2, *) {
                        await activity.end(nil, dismissalPolicy: .immediate)
                    } else {
                        await activity.end(using: nil, dismissalPolicy: .immediate)
                    }
                }
            }
        }
    }

    static func migrate(_ defaults: UserDefaults) -> Bool {
        let old = "newclass.reminders."
        let pickup = defaults.object(forKey: old + "pickupDate") != nil
        for field in ["periodicDate", "lastResult"] {
            let key = IOSBackground.prefix + field
            if defaults.object(forKey: key) == nil, let value = defaults.object(forKey: old + field) {
                defaults.set(value, forKey: key)
            }
            defaults.removeObject(forKey: old + field)
        }
        for field in ["pickupDate", "options", "snapshots", "armed", "readings"] {
            defaults.removeObject(forKey: old + field)
        }
        defaults.removeObject(forKey: "widget.courseActivity.enabled")
        return pickup
    }
}
