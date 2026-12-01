import Foundation
import HiCore
import Observation

/// 可经 SETTING 条改写 / 撤销的设置（design ux-v2 §5.17）。raw value 与 `setting_events.key` 一致（夹具用 `cloudAsk`）。
enum SettingKey: String, CaseIterable {
    case cloudAsk, sensitive, enterKey, launch, marginPlus

    var title: String {
        switch self {
        case .cloudAsk: L("Cloud answers")
        case .sensitive: L("Sensitive categories")
        case .enterKey: L("Return key")
        case .launch: L("On launch")
        case .marginPlus: L("Margin text +1")
        }
    }

    /// 可取的值（raw）。
    var values: [String] {
        switch self {
        case .cloudAsk: ["on", "own", "off"]
        case .sensitive, .marginPlus: ["on", "off"]
        case .enterKey: ["save", "newline"]
        case .launch: ["record", "keyboard"]
        }
    }

    func valueName(_ v: String) -> String {
        switch (self, v) {
        case (.cloudAsk, "on"), (.sensitive, "on"), (.marginPlus, "on"): L("On")
        case (.cloudAsk, "off"), (.sensitive, "off"), (.marginPlus, "off"): L("Off")
        case (.cloudAsk, "own"): L("Own key")
        case (.enterKey, "save"): L("Save")
        case (.enterKey, "newline"): L("New line")
        case (.launch, "record"): L("Ready to record")
        case (.launch, "keyboard"): L("Keyboard")
        default: v
        }
    }

    /// 「之后……」一行说明（Hi 的口吻：先说做了什么，再说能怎样）。
    func afterLine(_ v: String) -> String? {
        switch (self, v) {
        case (.cloudAsk, "off"): L("From now on, answers stay on this phone.")
        case (.cloudAsk, "on"): L("Answers go to DeepSeek, redacted on this phone first.")
        case (.cloudAsk, "own"): L("Answers go to your own model, redacted on this phone first.")
        case (.sensitive, "on"): L("Financial and ID details can be sent, after redaction.")
        case (.sensitive, "off"): L("Memories with financial or ID details stay on this phone.")
        case (.enterKey, "save"): L("Return saves what you wrote.")
        case (.enterKey, "newline"): L("Return starts a new line. Use the arrow to save.")
        case (.launch, "record"): L("Opens ready to record.")
        case (.launch, "keyboard"): L("Opens with the keyboard up.")
        case (.marginPlus, "on"): L("Hi's margin notes are one size larger.")
        case (.marginPlus, "off"): L("Hi's margin notes are the default size.")
        default: nil
        }
    }
}

/// SETTING 条的写入与撤销。变更 = 写 `HiSettings` + 在页内留一条 `setting_events`；撤销 = 反向写回 + `markSettingUndone`。
@MainActor
final class SettingsLedger {
    static let shared = SettingsLedger()
    weak var model: AppModel?

    func current(_ key: SettingKey) -> String {
        guard let s = model?.settings else { return key.values[0] }
        switch key {
        case .cloudAsk: switch s.modelSource { case .builtIn: return "on"; case .custom: return "own"; case .local: return "off" }
        case .sensitive: return s.allowSensitive ? "on" : "off"
        case .enterKey: return s.enterKeySaves ? "save" : "newline"
        case .launch: return s.launchToKeyboard ? "keyboard" : "record"
        case .marginPlus: return s.marginPlus ? "on" : "off"
        }
    }

    /// 只写值，不留痕（撤销用）。
    private func apply(_ key: SettingKey, _ value: String) {
        guard let model else { return }
        let s = model.settings
        switch key {
        case .cloudAsk: s.modelSource = value == "own" ? .custom : value == "off" ? .local : .builtIn
        case .sensitive: s.allowSensitive = value == "on"
        case .enterKey: s.enterKeySaves = value == "save"
        case .launch: s.launchToKeyboard = value == "keyboard"
        case .marginPlus: s.marginPlus = value == "on"
        }
        if key == .cloudAsk || key == .sensitive { model.rebuildBrain() }
    }

    /// 改一个设置并在页内留 SETTING 条。值没变则不留。返回事件 id。
    @discardableResult
    func change(_ key: SettingKey, to value: String) -> String? {
        guard let model, key.values.contains(value) else { return nil }
        let from = current(key)
        guard from != value else { return nil }
        apply(key, value)
        return model.noteStore.recordSetting(key: key.rawValue, from: from, to: value)
    }

    /// 撤销一条 SETTING：当前值仍是该条写入的值才反向写回（之后又被改过则不动）。
    func undo(eventID: String, key rawKey: String, from: String, to: String) {
        guard let model, let key = SettingKey(rawValue: rawKey), current(key) == to else { return }
        apply(key, from)
        model.noteStore.markSettingUndone(eventID)
    }

    /// 该条是否还能撤销。
    func canUndo(key rawKey: String, to: String, undone: Bool) -> Bool {
        guard !undone, let key = SettingKey(rawValue: rawKey) else { return false }
        return current(key) == to
    }
}
