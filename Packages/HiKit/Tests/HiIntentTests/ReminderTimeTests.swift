import Foundation
import Testing
@testable import HiIntent

// 基准时间：2026-12-03（周四）10:00，Asia/Shanghai。

@Suite struct ReminderTimeTests {
    static let cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        c.locale = Locale(identifier: "en_US_POSIX")
        c.firstWeekday = 2
        return c
    }()

    static func at(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 0, _ mi: Int = 0) -> Date {
        cal.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: mi))!
    }

    static let now = at(2026, 12, 3, 10, 0)

    private func parse(_ s: String, now: Date = ReminderTimeTests.now) -> ReminderDue? {
        ReminderTime.parse(s, now: now, calendar: Self.cal)
    }

    private let timed: [(String, String)] = [
        // 中文：日期词 + 钟点
        ("明早八点提醒我交报告", "2026-12-04T08:00"),
        ("明天早上8点开会", "2026-12-04T08:00"),
        ("明晚七点半吃饭", "2026-12-04T19:30"),
        ("今晚8点看球", "2026-12-03T20:00"),
        ("今天下午3点开会", "2026-12-03T15:00"),
        ("下午3点开会", "2026-12-03T15:00"),
        ("后天早上七点半起床", "2026-12-05T07:30"),
        ("大后天中午十二点", "2026-12-06T12:00"),
        ("明天晚上十二点", "2026-12-05T00:00"),
        ("下周三下午三点开会", "2026-12-09T15:00"),
        ("周五下午2点40", "2026-12-04T14:40"),
        ("周日下午去公园", "2026-12-06T15:00"),
        ("12月25日下午2点聚会", "2026-12-25T14:00"),
        ("2027年1月5日上午10点", "2027-01-05T10:00"),
        ("今晚", "2026-12-03T20:00"),
        ("明早", "2026-12-04T09:00"),
        // 中文：只有钟点（取之后最近的一次）
        ("3点开会", "2026-12-03T15:00"),
        ("7点吃饭", "2026-12-03T19:00"),
        ("上午9点开会", "2026-12-04T09:00"),
        ("15:30交报告", "2026-12-03T15:30"),
        ("10:30开会", "2026-12-03T10:30"),
        ("9点15分", "2026-12-03T21:15"),
        // 中文：相对时长
        ("半小时后提醒我关火", "2026-12-03T10:30"),
        ("半个小时后", "2026-12-03T10:30"),
        ("30分钟后喝水", "2026-12-03T10:30"),
        ("两小时后开会", "2026-12-03T12:00"),
        ("一个半小时后", "2026-12-03T11:30"),
        ("一刻钟后", "2026-12-03T10:15"),
        ("10分钟之后", "2026-12-03T10:10"),
        // 英文
        ("tomorrow at 8am", "2026-12-04T08:00"),
        ("tomorrow 8:30 pm", "2026-12-04T20:30"),
        ("call Bob tomorrow morning", "2026-12-04T09:00"),
        ("friday at 5pm", "2026-12-04T17:00"),
        ("next wednesday at 3pm", "2026-12-09T15:00"),
        ("tonight", "2026-12-03T20:00"),
        ("this evening", "2026-12-03T18:00"),
        ("at 3pm today", "2026-12-03T15:00"),
        ("at 5", "2026-12-03T17:00"),
        ("at noon tomorrow", "2026-12-04T12:00"),
        ("December 25th at 9am", "2026-12-25T09:00"),
        ("Dec 25, 2037 at 5pm", "2037-12-25T17:00"),
        ("12/25/2037 9am", "2037-12-25T09:00"),
        ("2027-02-03 14:00", "2027-02-03T14:00"),
        ("in 2 hours", "2026-12-03T12:00"),
        ("in 30 minutes", "2026-12-03T10:30"),
        ("in an hour", "2026-12-03T11:00"),
        ("in half an hour", "2026-12-03T10:30"),
        ("45 minutes from now", "2026-12-03T10:45"),
    ]

    @Test func timedTable() {
        var bad: [String] = []
        for (text, key) in timed {
            let due = parse(text)
            if due?.whenKey != key || due?.hasTimeOfDay != true { bad.append("\(text) -> \(due?.whenKey ?? "nil") want \(key)") }
        }
        #expect(bad.isEmpty, "\(bad.joined(separator: "\n"))")
    }

    private let dateOnly: [(String, String)] = [
        ("周五前给Aria回电话", "2026-12-04"),
        ("下周一交报告", "2026-12-07"),
        ("下周", "2026-12-07"),
        ("下周五", "2026-12-11"),
        ("这周六洗车", "2026-12-05"),
        ("周日", "2026-12-06"),
        ("3天后", "2026-12-06"),
        ("明天交房租", "2026-12-04"),
        ("后天", "2026-12-05"),
        ("12月25日", "2026-12-25"),
        ("3月5日", "2027-03-05"),
        ("下个月5号", "2027-01-05"),
        ("20号之前交表", "2026-12-20"),
        ("by friday", "2026-12-04"),
        ("next friday", "2026-12-11"),
        ("next week", "2026-12-07"),
        ("on monday", "2026-12-07"),
        ("tomorrow", "2026-12-04"),
        ("day after tomorrow", "2026-12-05"),
        ("in 3 days", "2026-12-06"),
        ("March 4", "2027-03-04"),
    ]

    @Test func dateOnlyTable() {
        var bad: [String] = []
        for (text, key) in dateOnly {
            let due = parse(text)
            if due?.whenKey != key || due?.hasTimeOfDay != false { bad.append("\(text) -> \(due?.whenKey ?? "nil") timed=\(String(describing: due?.hasTimeOfDay)) want \(key)") }
        }
        #expect(bad.isEmpty, "\(bad.joined(separator: "\n"))")
    }

    @Test func dateOnlyUsesDefaultHour() throws {
        let due = try #require(parse("下周一交报告"))
        #expect(due.date == Self.at(2026, 12, 7, 9, 0))
        let custom = try #require(ReminderTime.parse("下周一", now: Self.now, calendar: Self.cal, defaultHour: 18))
        #expect(custom.date == Self.at(2026, 12, 7, 18, 0))
    }

    @Test func dateValuesMatchKeys() throws {
        #expect(try #require(parse("明早八点")).date == Self.at(2026, 12, 4, 8, 0))
        #expect(try #require(parse("半小时后")).date == Self.at(2026, 12, 3, 10, 30))
        #expect(ReminderTime.date(in: "tomorrow at 8am", now: Self.now, calendar: Self.cal) == Self.at(2026, 12, 4, 8, 0))
    }

    @Test func todayDateOnlyAfterDefaultHourFallsBackToOneHourLater() throws {
        // 周四本身，默认 9 点已过：一小时后，key 仍是日期。
        let due = try #require(parse("周四前"))
        #expect(due.whenKey == "2026-12-03")
        #expect(due.date == Self.at(2026, 12, 3, 11, 0))
        #expect(due.hasTimeOfDay == false)
    }

    @Test func deadlineFlag() {
        #expect(parse("周五前给Aria回电话")?.isDeadline == true)
        #expect(parse("周五之前")?.isDeadline == true)
        #expect(parse("by friday")?.isDeadline == true)
        #expect(parse("before friday")?.isDeadline == true)
        #expect(parse("周五下午3点开会")?.isDeadline == false)
        #expect(parse("friday at 5pm")?.isDeadline == false)
    }

    @Test func noTimeOrInThePast() {
        for s in ["", "买牛奶", "Anna's number is 555-0142", "停车在B2-35", "昨天开会", "前天下午3点", "上周五", "last friday", "今天上午8点", "this morning at 8am",
                  "1/2 cup of sugar", "B2-35号车位", "hello world", "what is the capital of Australia", "30分钟前", "3 days ago"] {
            #expect(parse(s) == nil, "\(s)")
        }
    }

    @Test func midnightRollover() throws {
        // 周五 00:30 问“今晚8点”：仍是当天
        let late = Self.at(2026, 12, 4, 0, 30)
        #expect(parse("今晚8点", now: late)?.whenKey == "2026-12-04T20:00")
        // 晚上 11 点说“3点”：之后最近的 3 点是次日 15 点前的 03:00 吗？无时段词按下午理解 -> 次日 15:00
        let night = Self.at(2026, 12, 3, 23, 0)
        #expect(parse("3点", now: night)?.whenKey == "2026-12-04T15:00")
    }

    @Test func timeZoneIsRespected() throws {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        // 同一时刻 = 上海 10:00 = UTC 02:00；“明早八点”在 UTC 日历里是 12-04T08:00 UTC
        let due = try #require(ReminderTime.parse("明早八点", now: Self.now, calendar: utc))
        #expect(due.whenKey == "2026-12-04T08:00")
        #expect(due.date == utc.date(from: DateComponents(year: 2026, month: 12, day: 4, hour: 8))!)
    }

    @Test func invalidCalendarDatesAreRejected() {
        #expect(parse("2月30日") == nil)
        #expect(parse("2027-13-01") == nil)
    }

    // MARK: seconds and minutes (round 6, owner: "30s后提醒我一下")

    private let short: [(String, TimeInterval)] = [
        ("30s后提醒我一下", 30), ("30秒后", 30), ("30 秒钟后提醒我", 30), ("十秒后", 10), ("半分钟后", 30), ("一分钟后", 60),
        ("过5分钟提醒我", 300), ("过 5 分钟", 300), ("过半分钟叫我", 30), ("5分钟以后", 300), ("两分钟之后提醒我喝水", 120), ("90秒后", 90),
        ("30sec后", 30), ("5min后", 300), ("过两个小时", 7200),
        ("in 30 seconds", 30), ("remind me in 30 seconds", 30), ("in a minute", 60), ("in 5 min", 300), ("in 5 mins", 300),
        ("in 30s", 30), ("in 45 secs", 45), ("in a sec", 1), ("in half a minute", 30), ("in ten minutes", 600), ("in 2h", 7200),
        ("after 5 minutes", 300), ("30 seconds from now", 30), ("in a couple of minutes", 120), ("in thirty seconds", 30),
    ]

    @Test func secondsAndMinutesAreExactAndKeepTheDuration() {
        var bad: [String] = []
        let now = Self.now.addingTimeInterval(17)          // not on a minute: "in 30 seconds" must not round down to now
        for (text, secs) in short {
            let due = parse(text, now: now)
            if due?.date != now.addingTimeInterval(secs) || due?.after != secs || due?.hasTimeOfDay != true {
                bad.append("\(text) -> \(String(describing: due?.date.timeIntervalSince(now))) after=\(String(describing: due?.after)) want \(secs)")
            }
        }
        #expect(bad.isEmpty, "\(bad.joined(separator: "\n"))")
    }

    @Test func clockTimesHaveNoDuration() {
        #expect(parse("明早八点提醒我")?.after == nil)
        #expect(parse("tomorrow at 8am")?.after == nil)
        #expect(parse("in 3 days")?.after == nil)
    }

    @Test func notADurationFromNow() {
        for s in ["超过5分钟", "经过30秒", "不过5分钟就好", "30秒前", "5 minutes ago", "it took 30 seconds", "跑了5分钟"] {
            #expect(parse(s) == nil, "\(s)")
        }
    }

    @Test func alarmWords() {
        for s in ["一分钟后叫醒我", "定个闹钟", "明早七点的闹钟", "set an alarm for 7am", "wake me up in 20 minutes", "alarm in 30 seconds"] {
            #expect(ReminderTime.asksForAlarm(s), "\(s)")
        }
        for s in ["30s后提醒我一下", "remind me in 5 min", "提醒我开会", "the fire alarmist"] {
            #expect(!ReminderTime.asksForAlarm(s), "\(s)")
        }
    }

    @Test func zhNumerals() {
        #expect(ReminderTime.zhInt("八") == 8)
        #expect(ReminderTime.zhInt("十") == 10)
        #expect(ReminderTime.zhInt("十二") == 12)
        #expect(ReminderTime.zhInt("二十三") == 23)
        #expect(ReminderTime.zhInt("两") == 2)
        #expect(ReminderTime.zhInt("15") == 15)
        #expect(ReminderTime.zhInt("abc") == nil)
    }
}
