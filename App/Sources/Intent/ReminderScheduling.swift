import Foundation
import HiIntent
import UserNotifications

/// 提醒通知（意图规格 8.3 remind）：待办照样记下；找到时间才排一条本地通知。
/// 通知权限**第一次需要时**才问（不是启动时）；没有权限时诚实地说「通知关着」，不假装会响。
@MainActor
protocol ReminderScheduling: AnyObject {
    func schedule(id: String, text: String, at date: Date) async -> ReminderSchedule
    func cancel(id: String)
}

/// 系统本地通知。内容是用户自己写的那句话（锁屏会显示：这是用户明确要的提醒），截到 120 字符。
@MainActor
final class SystemReminderScheduler: ReminderScheduling {
    static let prefix = "chat.anet.hi.reminder."
    private var center: UNUserNotificationCenter { .current() }

    func schedule(id: String, text: String, at date: Date) async -> ReminderSchedule {
        var status = await center.notificationSettings().authorizationStatus
        if status == .notDetermined {
            let granted = (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
            status = granted ? .authorized : .denied
        }
        switch status {
        case .authorized, .provisional, .ephemeral: break
        default: return .denied
        }
        let c = UNMutableNotificationContent()
        c.title = V4.home("intent.reminder.title")
        c.body = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(120))
        c.sound = .default
        c.threadIdentifier = "chat.anet.hi.reminders"
        let comps = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        let req = UNNotificationRequest(identifier: Self.prefix + id, content: c, trigger: UNCalendarNotificationTrigger(dateMatching: comps, repeats: false))
        do { try await center.add(req); return .scheduled } catch { return .failed }
    }

    func cancel(id: String) {
        center.removePendingNotificationRequests(withIdentifiers: [Self.prefix + id])
    }
}

/// 夹具 / UI 测试：不碰系统通知（系统权限弹窗会挡住 UI 测试）。`granted = false` 用来演示「通知关着」的文案。
@MainActor
final class FixtureReminderScheduler: ReminderScheduling {
    var granted: Bool
    private(set) var scheduled: [String: Date] = [:]
    init(granted: Bool = true) { self.granted = granted }

    func schedule(id: String, text: String, at date: Date) async -> ReminderSchedule {
        guard granted else { return .denied }
        scheduled[id] = date
        return .scheduled
    }
    func cancel(id: String) { scheduled[id] = nil }
}
