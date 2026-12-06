import Foundation

// 公开 API（规格 §8.3 remind 行）：
//   ReminderTime.parse(_:now:calendar:defaultHour:) -> ReminderDue?   从文本里解析到期时间；找不到或已过去返回 nil。
//   ReminderTime.date(in:now:calendar:) -> Date?                        只要 Date。
//   ReminderDue                                                         date、规范化的 whenKey、是否带具体钟点、是否“某日前”。
//
// 解析顺序：相对时长（30秒后 / 过5分钟 / 半小时后 / in 30 seconds / in 2 hours）-> 日期锚点（明天、周五、下周三、12月25日、tomorrow、next friday）
// + 钟点（八点、下午3点、15:30、8am）-> 兜底 NSDataDetector（仅当前面都没命中，且文本含英文月份名）。
// 手写解析是主路径：NSDataDetector 无法注入“当前时间”，不可测。
//
// whenKey（规范化、与语言无关、可作去重 / 展示键）：
//   有具体钟点：`yyyy-MM-dd'T'HH:mm`（日历所在时区的本地时间），如 `2026-12-04T08:00`；
//   只有日期：  `yyyy-MM-dd`，date 取当天 defaultHour（缺省 9）点；当天且已过 9 点则取 now + 1 小时。
// 约定：
//   * 只有时段没有钟点：早上/上午/morning = 9，中午/noon = 12，下午/afternoon = 15，傍晚/evening = 18，晚上/今晚/tonight = 20。
//   * 没写日期只写钟点：取之后最近的一次（今天已过则明天）；1–6 点且无时段词时优先理解为下午（15 点之类）。
//   * `周五` / `friday` = 今天起（含今天）最近的周五；`下周五` / `next friday` = 下周一所在周的周五；`这周X` 已过去则无结果。
//   * “…前 / by / before” 只打 isDeadline 标记，date 仍是那一天的默认提醒时间。
//   * 已经过去的日期时间一律返回 nil。

public struct ReminderDue: Equatable, Sendable {
    public let date: Date
    public let whenKey: String
    public let hasTimeOfDay: Bool
    public let isDeadline: Bool
    /// A duration said relative to now ("in 30 seconds" = 30, "两小时后" = 7200); nil for a clock time or a date. Round 6: the
    /// receipt says it as said ("In 30 seconds"), and the notification is a time interval, not a calendar match.
    public let after: TimeInterval?

    public init(date: Date, whenKey: String, hasTimeOfDay: Bool, isDeadline: Bool, after: TimeInterval? = nil) {
        self.date = date; self.whenKey = whenKey; self.hasTimeOfDay = hasTimeOfDay; self.isDeadline = isDeadline; self.after = after
    }
}

public enum ReminderTime {
    public static func date(in text: String, now: Date, calendar: Calendar = .current) -> Date? {
        parse(text, now: now, calendar: calendar)?.date
    }

    public static func parse(_ text: String, now: Date, calendar: Calendar = .current, defaultHour: Int = 9) -> ReminderDue? {
        let t = DecisionSerializer.normalize(text).lowercased()
        guard !t.isEmpty else { return nil }
        let cal = calendar
        let deadline = isDeadline(t)

        if let due = relative(t, now: now, cal: cal, defaultHour: defaultHour, deadline: deadline) { return due }
        if let due = anchored(t, now: now, cal: cal, defaultHour: defaultHour, deadline: deadline) { return due }
        return detector(t, original: text, now: now, cal: cal, deadline: deadline)
    }

    // MARK: 相对时长

    /// A unit word said after a number, to seconds. zh and en, short forms included ("30s", "5 min", "2h"); days and weeks are
    /// handled as dates (nil here).
    private static func unitSeconds(_ u: String) -> Double? {
        let u = u.trimmingCharacters(in: .whitespaces)
        switch u {
        case "秒", "秒钟", "s", "sec", "secs", "second", "seconds": return 1
        case "分钟", "分", "min", "mins", "minute", "minutes", "m": return 60
        case "小时", "钟头", "个小时", "h", "hr", "hrs", "hour", "hours": return 3600
        default: return nil
        }
    }

    private static let zhUnits = "秒钟|秒|sec|secs|s|分钟|分|min|mins|小时|钟头|天|周|星期|礼拜"
    private static let enWords: [String: Double] = ["a": 1, "an": 1, "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7,
                                                     "eight": 8, "nine": 9, "ten": 10, "fifteen": 15, "twenty": 20, "thirty": 30, "forty": 40,
                                                     "forty-five": 45, "fifty": 50, "sixty": 60, "ninety": 90]

    /// Round 6 (owner: "30s后提醒我一下"): seconds and minutes in zh and en, said either way round: "30s后", "30秒后", "半分钟后",
    /// "一分钟后", "过5分钟", "5分钟以后", "in 30 seconds", "in a minute", "in 5 min", "30 seconds from now", "after 5 minutes".
    /// The date is exactly now + the duration (not rounded to the minute: "in 30 seconds" must not ring now), and `after` keeps
    /// the duration as said, so the receipt can say "in 30 seconds" and the notification can be a time interval.
    private static func relative(_ t: String, now: Date, cal: Calendar, defaultHour: Int, deadline: Bool) -> ReminderDue? {
        var seconds: TimeInterval?
        var days: Int?
        let zhN = #"\d+(?:\.\d+)?|[零一二两三四五六七八九十]{1,3}"#
        func zhUnit(_ n: Double, _ u: String) {
            switch u {
            case "天": days = Int(n)
            case "周", "星期", "礼拜": days = Int(n) * 7
            default: if let k = unitSeconds(u) { seconds = n * k }
            }
        }
        func zhNumber(_ s: String) -> Double? { Double(s) ?? zhInt(s).map(Double.init) }
        if let m = rx(#"(半个?小时|一个半小时|一刻钟|半分钟|半分|(\#(zhN))\s*个?\s*(\#(zhUnits)))\s*(?:之|以)?后"#, t) {
            let whole = m[1] ?? ""
            if whole.hasPrefix("半个") || whole == "半小时" { seconds = 1800 }
            else if whole.hasPrefix("半分") { seconds = 30 }
            else if whole.hasPrefix("一个半") { seconds = 5400 }
            else if whole.hasPrefix("一刻钟") { seconds = 900 }
            else if let n = zhNumber(m[2] ?? ""), let u = m[3] { zhUnit(n, u) }
        } else if let m = rx(#"(?<![超经度通不越])过\s*(半分钟|半个?小时|(\#(zhN))\s*个?\s*(\#(zhUnits)))"#, t) {
            // "过5分钟提醒我" (no 后): "过" + a duration. Not "超过 / 经过 / 不过 / 越过".
            let whole = m[1] ?? ""
            if whole.hasPrefix("半分") { seconds = 30 }
            else if whole.hasPrefix("半") { seconds = 1800 }
            else if let n = zhNumber(m[2] ?? ""), let u = m[3] { zhUnit(n, u) }
        } else if let m = rx(#"\b(?:in|after)\s+(an?|one|two|three|four|five|six|seven|eight|nine|ten|fifteen|twenty|thirty|forty-five|forty|fifty|sixty|ninety|half\s+an?|a\s+couple\s+of|\d+(?:\.\d+)?)\s*(seconds?|secs?|s|minutes?|mins?|m|hours?|hrs?|h|days?|weeks?)\b"#, t)
                    ?? rx(#"\b()(\d+)\s*(seconds?|secs?|minutes?|mins?|hours?|hrs?)\s+from\s+now\b"#, t).map({ [$0[0], $0[2], $0[3]] }) {
            let word = m[1] ?? ""
            let n: Double
            if word.hasPrefix("half") { n = 0.5 }
            else if word.hasPrefix("a couple") { n = 2 }
            else if let v = Double(word) { n = v }
            else { n = enWords[word] ?? 0 }
            let u = m[2] ?? ""
            if n > 0 {
                if u.hasPrefix("d") { days = Int(n.rounded()) }
                else if u.hasPrefix("w") { days = Int((n * 7).rounded()) }
                else if let k = unitSeconds(u) { seconds = n * k }
            }
        }
        if let s = seconds, s > 0 {
            let d = now.addingTimeInterval(s)
            return ReminderDue(date: d, whenKey: key(d, cal, timed: true), hasTimeOfDay: true, isDeadline: deadline, after: s)
        }
        if let n = days, n > 0 {
            let day = cal.date(byAdding: .day, value: n, to: cal.startOfDay(for: now))!
            return dateOnly(day, now: now, cal: cal, defaultHour: defaultHour, deadline: deadline)
        }
        return nil
    }

    /// The words ask for an alarm, not only a reminder: "闹钟", "闹铃", "叫醒我", "set an alarm", "wake me". The app then rings an
    /// AlarmKit alarm when Hi is allowed to, else it sets a notification and says so.
    public static func asksForAlarm(_ text: String) -> Bool {
        let t = DecisionSerializer.normalize(text).lowercased()
        if ["闹钟", "闹铃", "叫醒我", "叫我起床"].contains(where: t.contains) { return true }
        return rx(#"\b(alarms?|wake\s+me(\s+up)?)\b"#, t) != nil
    }

    // MARK: 日期锚点 + 钟点

    private enum Period {
        case earlyMorning, morning, noon, afternoon, dusk, evening
        var defaultHour: Int {
            switch self {
            case .earlyMorning: 6
            case .morning: 9
            case .noon: 12
            case .afternoon: 15
            case .dusk: 18
            case .evening: 20
            }
        }
        /// 12 小时制数字 + 时段 -> 24 小时制。
        func hour(_ h: Int) -> Int {
            switch self {
            case .earlyMorning: return h == 12 ? 0 : h
            case .morning: return h
            case .noon: return (1...6).contains(h) ? h + 12 : h
            case .afternoon, .dusk: return h < 12 ? h + 12 : h
            case .evening: return h == 12 ? 0 : (h < 6 ? h : (h < 12 ? h + 12 : h))
            }
        }
        static func zh(_ s: String) -> Period? {
            switch s {
            case "凌晨", "半夜": .earlyMorning
            case "清晨", "早上", "早晨", "早", "上午": .morning
            case "中午": .noon
            case "午后", "下午": .afternoon
            case "傍晚": .dusk
            case "晚上", "晚", "夜里": .evening
            default: nil
            }
        }
    }

    private static let zhPeriod = "凌晨|半夜|清晨|早上|早晨|早|上午|中午|午后|下午|傍晚|晚上|晚|夜里"
    private static let zhNum = #"\d{1,2}|[零一二两三四五六七八九十]{1,3}"#

    private struct Clock { var hour: Int; var minute: Int; var ambiguous: Bool }

    private static func anchored(_ t: String, now: Date, cal: Calendar, defaultHour: Int, deadline: Bool) -> ReminderDue? {
        let today = cal.startOfDay(for: now)
        func addDays(_ n: Int, _ d: Date) -> Date { cal.date(byAdding: .day, value: n, to: d)! }
        let todayWD = cal.component(.weekday, from: today)
        let mondayThisWeek = addDays(-((todayWD + 5) % 7), today)

        var anchor: Date?
        var impliedPeriod: Period?
        var isPlainWeekday = false
        var anchorIsToday = false

        // 1) 中文日期词
        if t.contains("大后天") { anchor = addDays(3, today) }
        else if t.contains("后天") { anchor = addDays(2, today) }
        else if let m = rx("明(天|日|早|晚|儿)", t) {
            anchor = addDays(1, today)
            if m[1] == "早" { impliedPeriod = .morning } else if m[1] == "晚" { impliedPeriod = .evening }
        } else if let m = rx("今(天|日|早|晚|儿)", t) {
            anchor = today; anchorIsToday = true
            if m[1] == "早" { impliedPeriod = .morning } else if m[1] == "晚" { impliedPeriod = .evening }
        } else if t.contains("昨天") || t.contains("前天") || t.contains("昨晚") {
            return nil
        }

        // 2) 星期（中文）
        let zhWD: [String: Int] = ["一": 2, "二": 3, "三": 4, "四": 5, "五": 6, "六": 7, "日": 1, "天": 1,
                                   "1": 2, "2": 3, "3": 4, "4": 5, "5": 6, "6": 7, "7": 1]
        if anchor == nil, let m = rx(#"(?<![0-9一二三四五六七八九十两几])(下下|下|这|本|上)?个?(?:周|星期|礼拜)([一二三四五六日天1-7])"#, t), let wd = zhWD[m[2] ?? ""] {
            switch m[1] ?? "" {
            case "下": anchor = addDays((wd + 5) % 7 + 7, mondayThisWeek)
            case "下下": anchor = addDays((wd + 5) % 7 + 14, mondayThisWeek)
            case "上": return nil
            case "这", "本": anchor = addDays((wd + 5) % 7, mondayThisWeek)
            default:
                anchor = addDays((wd - todayWD + 7) % 7, today); isPlainWeekday = true
            }
        } else if anchor == nil, rx(#"(?<![0-9一二三四五六七八九十两几])下个?(?:周|星期|礼拜)(?![一二三四五六日天0-9])"#, t) != nil {
            anchor = addDays(7, mondayThisWeek)
        }

        // 3) 显式日期
        if anchor == nil {
            let y = cal.component(.year, from: today)
            if let m = rx(#"(\d{4})[-/.](\d{1,2})[-/.](\d{1,2})"#, t), let yy = Int(m[1] ?? ""), let mm = Int(m[2] ?? ""), let dd = Int(m[3] ?? "") {
                anchor = makeDay(yy, mm, dd, cal)
                if anchor == nil { return nil }
            } else if let m = rx(#"(?<![\d/])(\d{1,2})/(\d{1,2})/(\d{4})(?![\d/])"#, t), var a = Int(m[1] ?? ""), var b = Int(m[2] ?? ""), let yy = Int(m[3] ?? "") {
                if a > 12, b <= 12 { swap(&a, &b) }   // 美式 月/日/年；第一段超过 12 时按 日/月/年
                anchor = makeDay(yy, a, b, cal)
                if anchor == nil { return nil }
            } else if let m = rx(#"下个?月\s*(\d{1,2})\s*[日号]"#, t), let dd = Int(m[1] ?? "") {
                let base = cal.date(byAdding: .month, value: 1, to: today)!
                anchor = makeDay(cal.component(.year, from: base), cal.component(.month, from: base), dd, cal)
            } else if let m = rx(#"(?:(\d{4})\s*年\s*)?(\d{1,2})\s*月\s*(\d{1,2})\s*[日号]?"#, t), let mm = Int(m[2] ?? ""), let dd = Int(m[3] ?? "") {
                if let yy = Int(m[1] ?? "") { anchor = makeDay(yy, mm, dd, cal); if anchor == nil { return nil } }
                else { anchor = rollForward(mm, dd, year: y, today: today, cal: cal) }
            } else if let m = rx(#"\b(january|february|march|april|may|june|july|august|september|october|november|december|jan|feb|mar|apr|jun|jul|aug|sept|sep|oct|nov|dec)\.?\s+(\d{1,2})(?:st|nd|rd|th)?\b(?:,?\s*(\d{4})\b)?"#, t),
                      let mm = ["jan": 1, "feb": 2, "mar": 3, "apr": 4, "may": 5, "jun": 6, "jul": 7, "aug": 8, "sep": 9, "sept": 9, "oct": 10, "nov": 11, "dec": 12,
                                "january": 1, "february": 2, "march": 3, "april": 4, "june": 6, "july": 7, "august": 8, "september": 9, "october": 10, "november": 11, "december": 12][m[1] ?? ""],
                      let dd = Int(m[2] ?? "") {
                if let yy = Int(m[3] ?? "") { anchor = makeDay(yy, mm, dd, cal); if anchor == nil { return nil } }
                else { anchor = rollForward(mm, dd, year: y, today: today, cal: cal) }
            } else if let m = rx(#"(?<![\d月.:/-])(\d{1,2})\s*[日号](?![线楼店院厢口门座仓])"#, t), let dd = Int(m[1] ?? "") {
                // 本月 N 号；已过则下月
                let mm = cal.component(.month, from: today)
                if let d = makeDay(y, mm, dd, cal), d >= today { anchor = d }
                else {
                    let base = cal.date(byAdding: .month, value: 1, to: today)!
                    anchor = makeDay(cal.component(.year, from: base), cal.component(.month, from: base), dd, cal)
                }
            }
        }

        // 4) 英文日期词
        if anchor == nil {
            if t.contains("day after tomorrow") { anchor = addDays(2, today) }
            else if t.contains("tomorrow") { anchor = addDays(1, today) }
            else if t.contains("tonight") { anchor = today; anchorIsToday = true; impliedPeriod = .evening }
            else if let m = rx(#"\bthis\s+(morning|afternoon|evening)\b"#, t) {
                anchor = today; anchorIsToday = true
                impliedPeriod = m[1] == "morning" ? .morning : (m[1] == "afternoon" ? .afternoon : .dusk)
            } else if rx(#"\btoday\b"#, t) != nil { anchor = today; anchorIsToday = true }
            else if rx(#"\bnext\s+week\b"#, t) != nil { anchor = addDays(7, mondayThisWeek) }
            else if let m = rx(#"\b(next|this|last|on|by|before|until|every)?\s*(monday|tuesday|wednesday|thursday|friday|saturday|sunday)\b"#, t),
                    let wd = ["sunday": 1, "monday": 2, "tuesday": 3, "wednesday": 4, "thursday": 5, "friday": 6, "saturday": 7][m[2] ?? ""] {
                if m[1] == "last" { return nil }
                if m[1] == "next" { anchor = addDays((wd + 5) % 7 + 7, mondayThisWeek) }
                else { anchor = addDays((wd - todayWD + 7) % 7, today); isPlainWeekday = true }
            }
            if anchor != nil, impliedPeriod == nil, rx(#"\b(morning)\b"#, t) != nil { impliedPeriod = .morning }
            else if anchor != nil, impliedPeriod == nil, rx(#"\b(afternoon)\b"#, t) != nil { impliedPeriod = .afternoon }
            else if anchor != nil, impliedPeriod == nil, rx(#"\b(evening)\b"#, t) != nil { impliedPeriod = .dusk }
        }
        if anchor == today { anchorIsToday = true }

        // 5) 钟点
        var clock: Clock?
        var period = impliedPeriod
        if let m = rx("(\(zhPeriod))?\\s*(\(zhNum))\\s*[点时](?:\\s*(半|整|一刻|三刻|(?:\\d{1,2})\\s*分?))?", t), let h = zhInt(m[2] ?? ""), (0...24).contains(h) {
            let p = m[1].flatMap(Period.zh) ?? impliedPeriod
            period = p
            var minute = 0
            switch m[3] ?? "" {
            case "半": minute = 30
            case "一刻": minute = 15
            case "三刻": minute = 45
            case "", "整": minute = 0
            default: minute = Int((m[3] ?? "").filter(\.isNumber)) ?? 0
            }
            clock = makeClock(h, minute, p)
        } else if let m = rx(#"(?<![\d:])(\d{1,2})(?::(\d{2}))?\s*(a\.?m\.?|p\.?m\.?)(?![a-z])"#, t), var h = Int(m[1] ?? ""), (1...12).contains(h) {
            let pm = (m[3] ?? "").hasPrefix("p")
            if h == 12 { h = pm ? 12 : 0 } else if pm { h += 12 }
            clock = Clock(hour: h, minute: Int(m[2] ?? "") ?? 0, ambiguous: false)
        } else if let m = rx("(\(zhPeriod))?\\s*(?<![\\d:])(\\d{1,2})[:：](\\d{2})(?!\\d)", t), let h = Int(m[2] ?? ""), let mi = Int(m[3] ?? ""), h < 24, mi < 60 {
            let p = m[1].flatMap(Period.zh) ?? impliedPeriod
            period = p
            clock = makeClock(h, mi, p)
        } else if let m = rx(#"\bat\s+(\d{1,2})(?::(\d{2}))?(?![\d:])(?!\s*(?:a\.?m|p\.?m))"#, t) ?? rx(#"\b(\d{1,2})\s*o'?clock\b"#, t).map({ [$0[0], $0[1], nil] as [String?] }),
                  let h = Int(m[1] ?? ""), (0...23).contains(h) {
            clock = makeClock(h, Int(m[2] ?? "") ?? 0, impliedPeriod)
        } else if rx(#"\bnoon\b"#, t) != nil || t.contains("正午") {
            clock = Clock(hour: 12, minute: 0, ambiguous: false)
        } else if rx(#"\bmidnight\b"#, t) != nil {
            clock = Clock(hour: 0, minute: 0, ambiguous: false)
        }

        // 只有时段词（没有钟点）：用默认钟点。
        if clock == nil {
            if period == nil {
                if let m = rx("(早上|早晨|上午|中午|下午|傍晚|晚上|凌晨|清晨|夜里)", t) { period = Period.zh(m[1] ?? "") }
                else if anchor == nil {
                    if rx(#"\b(this\s+)?morning\b"#, t) != nil { period = .morning }
                    else if rx(#"\bafternoon\b"#, t) != nil { period = .afternoon }
                    else if rx(#"\bevening\b"#, t) != nil { period = .dusk }
                }
            }
            if let p = period {
                clock = Clock(hour: p.defaultHour, minute: 0, ambiguous: false)
            }
        }

        if anchor == nil && clock == nil { return nil }

        // 6) 组合
        func set(_ day: Date, _ c: Clock) -> Date? {
            // 晚上 12 点 = 次日 0 点
            var d = day
            if c.hour == 0, period == .evening, c.minute == 0 { d = addDays(1, day) }
            return cal.date(bySettingHour: c.hour, minute: c.minute, second: 0, of: d)
        }

        if let day = anchor {
            guard let c = clock else {
                return dateOnly(day, now: now, cal: cal, defaultHour: defaultHour, deadline: deadline)
            }
            guard var d = set(day, c) else { return nil }
            if c.ambiguous, anchorIsToday, d <= now, c.hour < 12, let d2 = set(day, Clock(hour: c.hour + 12, minute: c.minute, ambiguous: false)) { d = d2 }
            if d <= now, isPlainWeekday { d = addDays(7, d) }
            guard d > now else { return nil }
            return ReminderDue(date: d, whenKey: key(d, cal, timed: true), hasTimeOfDay: true, isDeadline: deadline)
        }
        guard let c = clock else { return nil }
        let candidates = c.ambiguous && c.hour < 12 ? [c.hour, c.hour + 12] : [c.hour]
        for dayOffset in 0...1 {
            for h in candidates {
                if let d = set(addDays(dayOffset, today), Clock(hour: h, minute: c.minute, ambiguous: false)), d > now {
                    return ReminderDue(date: d, whenKey: key(d, cal, timed: true), hasTimeOfDay: true, isDeadline: deadline)
                }
            }
        }
        return nil
    }

    /// 没写时段词的钟点：>= 13 点原样；1–6 点倾向下午；7–11 点上午；12 点中午；0 点午夜。
    /// ambiguous 仅当“没有日期锚点”时才让调用方在 h 与 h+12 间择最近。
    private static func makeClock(_ h: Int, _ minute: Int, _ p: Period?) -> Clock {
        if let p { return Clock(hour: p.hour(h) % 24, minute: minute, ambiguous: false) }
        if h >= 13 || h == 0 || h == 12 { return Clock(hour: h % 24, minute: minute, ambiguous: false) }
        if (7...11).contains(h) { return Clock(hour: h, minute: minute, ambiguous: true) }
        return Clock(hour: h + 12, minute: minute, ambiguous: false)
    }

    private static func dateOnly(_ day: Date, now: Date, cal: Calendar, defaultHour: Int, deadline: Bool) -> ReminderDue? {
        guard var d = cal.date(bySettingHour: defaultHour, minute: 0, second: 0, of: day) else { return nil }
        if d <= now {
            // 今天且已过默认钟点：一小时后；更早的日子无意义。
            guard cal.isDate(day, inSameDayAs: now) else { return nil }
            d = Date(timeIntervalSinceReferenceDate: floor((now.timeIntervalSinceReferenceDate + 3600) / 60) * 60)
        }
        return ReminderDue(date: d, whenKey: key(day, cal, timed: false), hasTimeOfDay: false, isDeadline: deadline)
    }

    private static func makeDay(_ y: Int, _ m: Int, _ d: Int, _ cal: Calendar) -> Date? {
        guard (1...12).contains(m), (1...31).contains(d) else { return nil }
        var c = DateComponents(); c.year = y; c.month = m; c.day = d
        guard let date = cal.date(from: c) else { return nil }
        // 2 月 30 日之类会被日历滚到下月：检测并拒绝。
        guard cal.component(.day, from: date) == d, cal.component(.month, from: date) == m else { return nil }
        return cal.startOfDay(for: date)
    }

    private static func rollForward(_ m: Int, _ d: Int, year: Int, today: Date, cal: Calendar) -> Date? {
        if let x = makeDay(year, m, d, cal), x >= today { return x }
        return makeDay(year + 1, m, d, cal)
    }

    private static func isDeadline(_ t: String) -> Bool {
        if t.contains("之前") { return true }
        if rx(#"[一二三四五六日天号日晚点时]\s*前"#, t) != nil { return true }
        return rx(#"\b(by|before|until|due|no later than)\b"#, t) != nil
    }

    private static func key(_ d: Date, _ cal: Calendar, timed: Bool) -> String {
        let c = cal.dateComponents([.year, .month, .day, .hour, .minute], from: d)
        let day = String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
        return timed ? day + String(format: "T%02d:%02d", c.hour ?? 0, c.minute ?? 0) : day
    }

    // MARK: NSDataDetector 兜底

    private static func detector(_ t: String, original: String, now: Date, cal: Calendar, deadline: Bool) -> ReminderDue? {
        let hasMonth = rx(#"\b(january|february|march|april|may|june|july|august|september|october|november|december)\b"#, t) != nil
        // 只在出现英文月份名时兜底：数字串（1/2、555-0142）会被 NSDataDetector 误当日期。
        guard hasMonth else { return nil }
        guard let dd = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.date.rawValue) else { return nil }
        let ns = original as NSString
        let m = dd.matches(in: original, options: [], range: NSRange(location: 0, length: ns.length))
        for r in m {
            guard let d = r.date, d > now else { continue }
            let comps = cal.dateComponents([.hour, .minute, .second], from: d)
            // 无钟点的日期 NSDataDetector 会给 12:00，当作只有日期。
            let hasTime = !((comps.hour == 12 || comps.hour == 0) && comps.minute == 0)
            if hasTime { return ReminderDue(date: d, whenKey: key(d, cal, timed: true), hasTimeOfDay: true, isDeadline: deadline) }
            return dateOnly(cal.startOfDay(for: d), now: now, cal: cal, defaultHour: 9, deadline: deadline)
        }
        return nil
    }

    // MARK: 工具

    /// 返回首个匹配的各捕获组（0 = 整体）；未参与匹配的组为 nil。
    static func rx(_ pattern: String, _ s: String) -> [String?]? {
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
        let ns = s as NSString
        guard let m = re.firstMatch(in: s, options: [], range: NSRange(location: 0, length: ns.length)) else { return nil }
        return (0..<m.numberOfRanges).map { i in
            let r = m.range(at: i)
            return r.location == NSNotFound ? nil : ns.substring(with: r)
        }
    }

    /// 阿拉伯数字或中文数字（0–99）。
    static func zhInt(_ s: String) -> Int? {
        let s = s.trimmingCharacters(in: .whitespaces)
        if s.isEmpty { return nil }
        if let v = Int(s) { return v }
        let digit: [Character: Int] = ["零": 0, "一": 1, "二": 2, "两": 2, "三": 3, "四": 4, "五": 5, "六": 6, "七": 7, "八": 8, "九": 9]
        if let i = s.firstIndex(of: "十") {
            let left = String(s[s.startIndex..<i])
            let right = String(s[s.index(after: i)...])
            let l = left.isEmpty ? 1 : (left.count == 1 ? digit[left.first!] : nil)
            let r = right.isEmpty ? 0 : (right.count == 1 ? digit[right.first!] : nil)
            guard let l, let r else { return nil }
            return l * 10 + r
        }
        guard s.count == 1, let v = digit[s.first!] else { return nil }
        return v
    }
}
