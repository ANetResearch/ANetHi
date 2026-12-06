import Foundation
import HiCore
import HiDesign
import HiIntent

/// 意图路由的文案与图标（意图规格 8.4、9）。文字全在 V4Home 表里（英文在前，zh-Hans 同表），这里只选 key。
enum IntentCopy {
    // MARK: 模式词（规格 9）

    static func label(_ mode: IntentMode, place: TaskPlace? = nil) -> String {
        switch mode {
        case .note: V4.home("mode.note")
        case .remind: V4.home("mode.remind")
        case .recall: V4.home("mode.recall")
        case .chat: V4.home("mode.chat")
        case .task: V4.home(place == .computer ? "mode.task.computer" : "mode.task.phone")
        case .reply: V4.home("mode.reply")
        case .app: V4.home("mode.app")
        }
    }

    static func label(_ c: ModeChoice) -> String { label(c.mode, place: c.place) }

    /// 菜单里每行的 lucide 图标（ICON-STD v1：16 pt，`mutedForeground`）。
    static func icon(_ mode: IntentMode, place: TaskPlace? = nil) -> LucideIcon {
        switch mode {
        case .note: .penLine
        case .remind: .bell
        case .recall: .memory
        case .chat: .hi
        case .task: place == .computer ? .laptop : .smartphone
        case .reply: .arrowLeft
        case .app: .sliders
        }
    }

    static func icon(_ c: ModeChoice) -> LucideIcon { icon(c.mode, place: c.place) }

    // MARK: 发送之后的一行（规格 8.4）

    /// 提醒时间说成话：「today at 3:00 PM」「tomorrow at 8:00 AM」「Friday at 9:00 AM」「Dec 12 at 9:00 AM」；
    /// 中文「今天 15:00」「明天 8:00」「周五 9:00」「12月12日 9:00」。不说年份（一年内），不说秒。
    static func time(_ d: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        let locale = Locale.hi
        let zh = locale.identifier.hasPrefix("zh")
        var cal = calendar
        cal.locale = locale
        let base = Date.FormatStyle(locale: locale, calendar: cal, timeZone: cal.timeZone)
        // 中文用 24 小时、不补零（「8:00」「15:00」）；英文跟随语言习惯（「8:00 AM」）。
        let clock = zh ? "\(cal.component(.hour, from: d)):" + String(format: "%02d", cal.component(.minute, from: d))
                       : d.formatted(base.hour().minute())
        let days = cal.dateComponents([.day], from: cal.startOfDay(for: now), to: cal.startOfDay(for: d)).day ?? 99
        let day: String
        switch days {
        case 0: day = V4.home("when.today")
        case 1: day = V4.home("when.tomorrow")
        case 2...6: day = d.formatted(base.weekday(zh ? .abbreviated : .wide))
        default:
            let sameYear = cal.component(.year, from: d) == cal.component(.year, from: now)
            day = sameYear ? d.formatted(base.month(zh ? .defaultDigits : .abbreviated).day())
                           : d.formatted(base.year().month(zh ? .defaultDigits : .abbreviated).day())
        }
        return V4.home("when.at", day, clock)
    }

    /// A duration said relative to now, said back the same way (round 6): "30 seconds" / "30 秒", "5 minutes" / "5 分钟",
    /// "1 min 30 s" / "1 分 30 秒", "1 h 15 min". nil under a second and from an hour and a half up (a clock time reads better).
    static func duration(_ seconds: TimeInterval) -> String? {
        let s = Int(seconds.rounded())
        guard s >= 1, s < 5400 else { return nil }
        let m = s / 60, r = s % 60
        switch (m, r) {
        case (0, 1): return V4.home("when.second.one")
        case (0, _): return V4.home("when.seconds", s)
        case (1, 0): return V4.home("when.minute.one")
        case (2..<60, 0): return V4.home("when.minutes", m)
        case (1..<60, _): return V4.home("when.minutes.seconds", m, r)
        case (60, 0): return V4.home("when.hour.one")
        default: return V4.home("when.hour.minutes", m - 60)
        }
    }

    /// Trace / Stage 上说「发生了什么」的一句话。失败没有这一句（失败有自己的提示）。
    /// `relative`: a reminder said as a duration reads "Reminder in 30 seconds" / "30 秒后提醒你" (the receipt right after the send);
    /// false for a line that stays on (it would go stale), which says the clock time.
    static func line(for o: IntentOutcome, relative: Bool = true) -> V4Sentence? {
        let after = relative ? o.reminderAfter.flatMap(duration) : nil
        switch o.kind {
        case .kept: return .home("intent.out.kept")
        case .todo(.scheduled(let d)):
            if let after { return .home("intent.out.remind.in", .text(after)) }
            return .home("intent.out.remind.at", .text(time(d, now: o.at)))
        case .todo(.alarm(let d)):
            if let after { return .home("intent.out.alarm.in", .text(after)) }
            return .home("intent.out.alarm.at", .text(time(d, now: o.at)))
        case .todo(.alarmOff(let d)):
            if let after { return .home("intent.out.alarm.off.in", .text(after)) }
            return .home("intent.out.alarm.off", .text(time(d, now: o.at)))
        case .todo(.notificationsOff(let d)): return .home("intent.out.remind.off", .text(time(d, now: o.at)))
        case .todo(.failed(let d)): return .home("intent.out.remind.fail", .text(time(d, now: o.at)))
        case .todo(.noTime): return .home("intent.out.todo")
        case .asking: return .home("intent.out.asking")
        case .answering: return .home("intent.out.chat")
        case .task(let r):
            switch r {
            case .phone: return .home("intent.out.task.phone")
            // The model wanted the computer; none is paired, so this phone does it now (spec 8.2 rule 2). Said honestly.
            case .phoneUnpaired: return .home("intent.out.task.unpaired")
            case .computer: return .home("intent.out.task.computer")
            case .queuedForPairing: return .home("intent.out.task.queued")
            case .unavailable: return nil
            }
        case .approval: return .home("intent.out.approval")
        case .answered: return .home("intent.out.answered")
        case .redirected: return .home("intent.out.redirected")
        case .followUp: return .home("intent.out.followup")
        case .amended: return .home("intent.out.amended")
        case .command(let c):
            if case .deleteLastKept = c { return .home("intent.out.deleted") }
            return .home("intent.out.done")
        case .notCommand: return .home("intent.out.notcommand")
        case .undone: return .home("intent.out.undone")
        case .nothingToUndo: return .home("intent.out.nothing")
        case .failed: return nil
        }
    }

    static func glyph(for o: IntentOutcome) -> TraceGlyph {
        switch o.kind {
        case .kept, .amended: .note
        case .todo: .remind
        case .asking: .ask
        case .answering, .followUp, .answered, .notCommand: .chat
        case .redirected: .taskRunning
        case .task(let r): r == .phone ? .taskRunning : .taskQueued
        case .approval: .approval
        case .command, .undone, .nothingToUndo: .command
        case .failed: .note
        }
    }

    /// 这一行作为 Trace 的样子（点按：有记下的那条就打开它）。
    static func trace(for o: IntentOutcome) -> TraceItem? {
        guard let sentence = line(for: o) else { return nil }
        return TraceItem(id: "intent:" + o.id.uuidString, entryID: o.noteID, glyph: glyph(for: o), text: sentence, at: o.at)
    }
}
