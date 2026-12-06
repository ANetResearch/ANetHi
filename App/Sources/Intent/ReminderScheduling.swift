import AlarmKit
import Foundation
import HiCore
import HiDesign
import HiIntent
import OSLog
import SwiftUI
import UserNotifications

private let remindLog = Logger(subsystem: "chat.anet.hi", category: "remind")

/// 提醒通知（意图规格 8.3 remind）：待办照样记下；找到时间才排一条本地通知。
/// 通知权限**第一次需要时**才问（不是启动时）；没有权限时诚实地说「通知关着」，不假装会响。
///
/// Round 6 (owner: "30s后提醒我一下" must ring in 30 s): a duration said relative to now ("in 30 seconds", "过5分钟") is a
/// time-interval notification, not a calendar match on the minute (which dropped the seconds and could land in the past). When the
/// words ask for an alarm ("闹钟", "wake me"), an AlarmKit alarm rings instead, if Hi may set alarms (asked at that moment, once);
/// denied, a notification is set and the receipt says alarms are off.
@MainActor
protocol ReminderScheduling: AnyObject {
    func schedule(id: String, text: String, due: ReminderDue, alarm: Bool) async -> ReminderSchedule
    func cancel(id: String)
}

/// 系统本地通知。内容是用户自己写的那句话（锁屏会显示：这是用户明确要的提醒），截到 120 字符。
@MainActor
final class SystemReminderScheduler: ReminderScheduling {
    static let prefix = "chat.anet.hi.reminder."
    private var center: UNUserNotificationCenter { .current() }

    func schedule(id: String, text: String, due: ReminderDue, alarm: Bool) async -> ReminderSchedule {
        if alarm {
            switch await HiAlarms.shared.schedule(id: id, text: text, at: due.date) {
            case .set: return .alarm
            case .denied:
                // Alarms are off for Hi: a notification still reminds, and the receipt says why it is not an alarm.
                let r = await notify(id: id, text: text, due: due)
                return r == .scheduled ? .alarmOff : r
            case .failed: break          // AlarmKit refused (limit, error): the notification below
            }
        }
        return await notify(id: id, text: text, due: due)
    }

    private func notify(id: String, text: String, due: ReminderDue) async -> ReminderSchedule {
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
        c.body = MarkdownPlain.line(text.trimmingCharacters(in: .whitespacesAndNewlines), limit: 120)     // lock screen: plain text only
        c.sound = .default
        c.threadIdentifier = "chat.anet.hi.reminders"
        let req = UNNotificationRequest(identifier: Self.prefix + id, content: c, trigger: Self.trigger(for: due, now: Date()))
        do { try await center.add(req); return .scheduled } catch {
            remindLog.error("reminder not scheduled: \(error.localizedDescription, privacy: .public)")
            return .failed
        }
    }

    /// A duration from now -> a time interval counted from now (the permission prompt may have taken a few seconds: the reminder
    /// still rings when the said duration is over, at least 1 s from now). A clock time or a date -> a calendar match, so it follows
    /// the wall clock across time-zone and daylight-saving changes.
    nonisolated static func trigger(for due: ReminderDue, now: Date) -> UNNotificationTrigger {
        if due.after != nil {
            return UNTimeIntervalNotificationTrigger(timeInterval: max(1, due.date.timeIntervalSince(now)), repeats: false)
        }
        let comps = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: due.date)
        return UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)
    }

    func cancel(id: String) {
        center.removePendingNotificationRequests(withIdentifiers: [Self.prefix + id])
        HiAlarms.shared.cancel(id: id)
    }
}

/// AlarmKit (iOS 26): one alarm per reminder, rung at a fixed date, no countdown (nothing is added to the Dynamic Island before it
/// rings). The alarm id is kept per reminder id, so Change / undo can cancel it.
@MainActor
final class HiAlarms {
    static let shared = HiAlarms()
    enum Result: Equatable { case set, denied, failed }

    private static let mapKey = "hi.alarms.v1"
    private var map: [String: String] {
        get { UserDefaults.standard.dictionary(forKey: Self.mapKey) as? [String: String] ?? [:] }
        set { UserDefaults.standard.set(newValue, forKey: Self.mapKey) }
    }

    /// Asks for the permission at this moment (the words asked for an alarm), once; afterwards the answer stands.
    func schedule(id: String, text: String, at date: Date) async -> Result {
        let m = AlarmManager.shared
        var state = m.authorizationState
        if state == .notDetermined { state = (try? await m.requestAuthorization()) ?? .denied }
        guard state == .authorized else { return .denied }
        let title = LocalizedStringResource(stringLiteral: String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(60)))
        let alert: AlarmPresentation.Alert
        if #available(iOS 26.1, *) {
            alert = AlarmPresentation.Alert(title: title)
        } else {
            alert = AlarmPresentation.Alert(title: title, stopButton: AlarmButton(text: LocalizedStringResource(stringLiteral: V4.home("alarm.stop")), textColor: Color.sh.primaryForeground, systemImageName: "stop.fill"))
        }
        let attrs = AlarmAttributes<HiAlarmMetadata>(presentation: AlarmPresentation(alert: alert), metadata: HiAlarmMetadata(), tintColor: Color.sh.primary)
        let alarmID = UUID()
        do {
            let config = AlarmManager.AlarmConfiguration<HiAlarmMetadata>(schedule: .fixed(date), attributes: attrs)
            _ = try await m.schedule(id: alarmID, configuration: config)
            var mm = map; mm[id] = alarmID.uuidString; map = mm
            return .set
        } catch {
            remindLog.error("alarm not set: \(error.localizedDescription, privacy: .public)")
            return .failed
        }
    }

    func cancel(id: String) {
        var mm = map
        guard let raw = mm.removeValue(forKey: id), let uuid = UUID(uuidString: raw) else { return }
        map = mm
        try? AlarmManager.shared.cancel(id: uuid)
    }
}

nonisolated struct HiAlarmMetadata: AlarmMetadata {}

/// 夹具 / UI 测试：不碰系统通知（系统权限弹窗会挡住 UI 测试）。`granted = false` 用来演示「通知关着」的文案。
@MainActor
final class FixtureReminderScheduler: ReminderScheduling {
    var granted: Bool
    /// Alarms allowed (`-HiAlarms denied` shows the honest line).
    var alarmsGranted = true
    private(set) var scheduled: [String: Date] = [:]
    init(granted: Bool = true) { self.granted = granted }

    func schedule(id: String, text: String, due: ReminderDue, alarm: Bool) async -> ReminderSchedule {
        guard granted else { return alarm && alarmsGranted ? .alarm : .denied }
        scheduled[id] = due.date
        if alarm { return alarmsGranted ? .alarm : .alarmOff }
        return .scheduled
    }
    func cancel(id: String) { scheduled[id] = nil }
}
