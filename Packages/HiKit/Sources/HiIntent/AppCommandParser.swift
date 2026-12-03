import Foundation
import HiCore

// 公开 API（规格 §8.3 app 行）：
//   AppCommandParser.parse(_:) -> AppCommand?
//   AppCommand：setLanguage(AppLanguage)、openPage(AppPage)、undoLast、deleteLastKept、search(String)
//   AppPage：memory、tasks、approvals、agents、settings、insights、calendar
// 确定性命令解析，中英双语。整句必须完整匹配一种命令（前面允许“请 / 帮我 / please”这类客气话，
// 后面允许句末标点和“吧 / 一下 / please”），否则返回 nil：不把普通句子（“用中文回答我”“delete the last paragraph”）当命令。
// 没有匹配时调用方改走 chat 并给出提示（规格 §8.3）。

public enum AppPage: String, CaseIterable, Sendable, Hashable {
    case memory, tasks, approvals, agents, settings, insights, calendar
}

public enum AppCommand: Equatable, Sendable {
    case setLanguage(AppLanguage)
    case openPage(AppPage)
    case undoLast
    case deleteLastKept
    case search(String)
}

public enum AppCommandParser {
    public static func parse(_ text: String) -> AppCommand? {
        let norm = DecisionSerializer.normalize(text)
        guard !norm.isEmpty, DecisionSerializer.scalarCount(norm) <= 80 else { return nil }
        let core = stripPolite(trimEdges(norm))
        guard !core.isEmpty else { return nil }
        let lower = core.lowercased()

        if let q = parseSearch(core) { return .search(q) }
        if let l = parseLanguage(lower) { return .setLanguage(l) }
        if let p = parsePage(lower) { return .openPage(p) }
        if isUndo(lower) { return .undoLast }
        if isDeleteLast(lower) { return .deleteLastKept }
        return nil
    }

    // MARK: 清理

    private static let edgePunct = CharacterSet(charactersIn: "。.!！?？,，、~～…;；:：\"'“”‘’ ")

    private static func trimEdges(_ s: String) -> String {
        s.trimmingCharacters(in: edgePunct)
    }

    /// 前置客气话（可叠加）与后置语气词。区分大小写不敏感。
    private static let politePrefixes = ["麻烦你", "麻烦", "请你", "请", "帮我", "帮忙", "你可以", "你能", "能不能", "可以", "我想要", "我想", "我要", "给我",
                                         "please ", "pls ", "can you ", "could you ", "would you ", "i want to ", "i'd like to ", "i would like to ", "let's ", "just ", "hey ", "hi "]
    private static let politeSuffixes = ["一下吧", "一下", "吧", "好吗", "可以吗", "谢谢", "谢了", "呗", " please", " pls", " for me", " now", " thanks"]

    private static func stripPolite(_ s: String) -> String {
        var out = s
        var changed = true
        while changed {
            changed = false
            for p in politePrefixes {
                if let r = out.range(of: p, options: [.anchored, .caseInsensitive]), r.upperBound < out.endIndex {
                    out = String(out[r.upperBound...]).trimmingCharacters(in: .whitespaces)
                    changed = true
                }
            }
            for p in politeSuffixes {
                if let r = out.range(of: p, options: [.anchored, .backwards, .caseInsensitive]), r.lowerBound > out.startIndex {
                    out = String(out[..<r.lowerBound]).trimmingCharacters(in: edgePunct)
                    changed = true
                }
            }
        }
        return out
    }

    private static func dropPrefix(_ s: String, _ prefixes: [String]) -> String? {
        for p in prefixes.sorted(by: { $0.unicodeScalars.count > $1.unicodeScalars.count }) where s.hasPrefix(p) {
            return String(s.dropFirst(p.count)).trimmingCharacters(in: .whitespaces)
        }
        return nil
    }

    private static func dropSuffixes(_ s: String, _ suffixes: [String]) -> String {
        var out = s
        var changed = true
        while changed {
            changed = false
            for p in suffixes.sorted(by: { $0.unicodeScalars.count > $1.unicodeScalars.count }) where out.hasSuffix(p) && out.count > p.count {
                out = String(out.dropLast(p.count)).trimmingCharacters(in: .whitespaces)
                changed = true
            }
        }
        return out
    }

    // MARK: 搜索

    private static func parseSearch(_ core: String) -> String? {
        let prefixes = ["search my notes for ", "search my notes about ", "search notes for ", "search memory for ", "search my memory for ", "search for ", "search ",
                        "搜索我的笔记", "搜索记忆", "搜索一下", "搜一下", "搜索", "查找"]
        for p in prefixes {
            guard let r = core.range(of: p, options: [.anchored, .caseInsensitive]) else { continue }
            let q = String(core[r.upperBound...]).trimmingCharacters(in: edgePunct)
            if !q.isEmpty { return q }
        }
        return nil
    }

    // MARK: 语言

    private static let zhNames: Set<String> = ["中文", "简体中文", "简体", "汉语", "中国话", "chinese", "mandarin", "zh", "zh-hans"]
    private static let enNames: Set<String> = ["英文", "英语", "english", "en"]

    private static func parseLanguage(_ t: String) -> AppLanguage? {
        var s = t
        if s.hasPrefix("把") { s.removeFirst() }
        let prefixes = ["切换到", "切换为", "切换成", "切到", "换成", "换到", "改成", "改为", "设置为", "设置成", "设为", "使用", "用",
                        "语言切换到", "语言切换为", "语言切换成", "语言改成", "语言改为", "语言设置为", "语言设为", "语言",
                        "界面切换到", "界面切换成", "界面改成", "界面语言切换到", "界面语言改成", "界面语言",
                        "switch language to ", "change language to ", "set language to ", "switch the language to ", "change the language to ", "set the language to ",
                        "switch the app to ", "change the app to ", "set the app to ", "switch to ", "change to ", "set to ", "use ", "language: ", "language "]
        guard let rest0 = dropPrefix(s, prefixes) else { return nil }
        var rest = dropSuffixes(rest0, ["界面", "语言", "版本", "版", "模式", "显示", "ui", "language", "mode"])
        rest = rest.trimmingCharacters(in: edgePunct)
        if zhNames.contains(rest) { return .zhHans }
        if enNames.contains(rest) { return .en }
        return nil
    }

    // MARK: 页面

    private static let pageWords: [String: AppPage] = [
        "记忆": .memory, "记忆库": .memory, "笔记": .memory, "备忘": .memory, "备忘录": .memory, "memory": .memory, "memories": .memory, "notes": .memory, "library": .memory,
        "任务": .tasks, "任务列表": .tasks, "tasks": .tasks, "task list": .tasks, "tasks list": .tasks,
        "审批": .approvals, "待审批": .approvals, "批准": .approvals, "approvals": .approvals, "approval": .approvals, "pending approvals": .approvals,
        "代理": .agents, "智能体": .agents, "agent": .agents, "agents": .agents,
        "设置": .settings, "设定": .settings, "偏好设置": .settings, "settings": .settings, "preferences": .settings, "setting": .settings,
        "洞察": .insights, "回顾": .insights, "统计": .insights, "insights": .insights, "digest": .insights,
        "日历": .calendar, "日程": .calendar, "calendar": .calendar, "schedule": .calendar,
    ]

    private static func parsePage(_ t: String) -> AppPage? {
        let prefixes = ["打开", "进入", "跳转到", "跳到", "转到", "切换到", "带我去", "带我到", "我要看", "显示", "看看", "查看", "看", "去", "到",
                        "go to ", "open ", "show me ", "show ", "take me to ", "goto ", "switch to ", "view ", "see "]
        guard var rest = dropPrefix(t, prefixes) else { return nil }
        for p in ["the ", "my ", "我的", "那个", "这个"] where rest.hasPrefix(p) { rest = String(rest.dropFirst(p.count)) }
        rest = dropSuffixes(rest, ["页面", "界面", "页", "标签", "tab", "page", "screen", "view"]).trimmingCharacters(in: edgePunct)
        return pageWords[rest]
    }

    // MARK: 撤销 / 删除上一条

    private static func isUndo(_ t: String) -> Bool {
        if ["undo", "undo that", "undo it", "undo last", "undo the last one", "undo the last thing", "undo last action", "undo the last action", "take that back", "revert that"].contains(t) { return true }
        guard t.contains("撤销") || t.contains("撤回") else { return false }
        return residue(t, removing: ["撤销", "撤回", "刚才", "刚刚", "刚", "上一步", "上一个", "上一条", "上一次", "上次", "最后一步", "最后一个", "最后一次", "的", "操作", "动作", "那个", "那条", "这个", "一下", "吧", "掉", "了", "一次"]).isEmpty
    }

    private static func isDeleteLast(_ t: String) -> Bool {
        let hasEn = t.range(of: "[a-z]", options: .regularExpression) != nil
        if hasEn {
            let tokens = t.split(whereSeparator: { !($0.isLetter || $0 == "'") }).map(String.init)
            let verbs: Set<String> = ["delete", "remove", "erase", "discard", "trash"]
            let markers: Set<String> = ["last", "previous", "just", "latest", "that", "recent"]
            let filler: Set<String> = ["the", "a", "an", "one", "note", "thing", "item", "entry", "memory", "i", "just", "kept", "saved", "stored", "wrote", "added", "it", "what", "you", "that", "this", "last", "previous", "latest", "recent", "message", "capture", "record", "my", "to", "me", "from", "memory", "notes", "of"]
            guard let first = tokens.first, verbs.contains(first) else { return false }
            let rest = tokens.dropFirst()
            return !rest.isEmpty && rest.allSatisfy { filler.contains($0) } && rest.contains { markers.contains($0) }
        }
        guard ["删掉", "删除", "删了", "去掉", "移除", "清除"].contains(where: t.contains) else { return false }
        guard ["刚才", "刚刚", "刚记", "刚存", "上一条", "上条", "最后一条", "最新一条", "最近一条", "那条", "这条", "上一个", "最后一个"].contains(where: t.contains) else { return false }
        return residue(t, removing: ["删掉", "删除", "删了", "去掉", "移除", "清除", "刚才", "刚刚", "刚记的", "刚记", "刚存的", "刚存", "上一条", "上条", "最后一条", "最新一条", "最近一条", "那条", "这条", "上一个", "最后一个",
                                    "把", "的", "了", "掉", "记录", "笔记", "备忘", "记忆", "那个", "这个", "一条", "条", "记下来", "存下来", "我", "记的", "存的", "保存的", "保存", "吧", "一下"]).isEmpty
    }

    /// 反复删去允许的片段（长的先删）；剩下的非空就说明还有别的内容，不是纯命令。
    private static func residue(_ s: String, removing parts: [String]) -> String {
        var out = s
        for p in parts.sorted(by: { $0.unicodeScalars.count > $1.unicodeScalars.count }) {
            out = out.replacingOccurrences(of: p, with: "")
        }
        return out.trimmingCharacters(in: edgePunct)
    }
}
