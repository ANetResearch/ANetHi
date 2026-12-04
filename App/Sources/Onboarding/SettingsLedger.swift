import Foundation
import HiCore
import Observation

/// 可经 SETTING 条改写 / 撤销的设置（design ux-v2 §5.17）。raw value 与 `setting_events.key` 一致（夹具用 `cloudAsk`）。
enum SettingKey: String, CaseIterable {
    case cloudAsk, sensitive, enterKey, launch, marginPlus
    // UX v3 §6.7（WP3）：语言类 / 字幕 / 问候
    case language, speech, liveCaptions, smartFix, quietGreeting
    // 文档 17 §12.1：Settings > Agents（锁屏上允许一次 / 锁屏显示任务 / 手机没法继续时）
    case agentAllowOnce, agentShowTask, agentDelegation
    // 文档 31 §3.6：Settings > Privacy 的「Paint cards」开关与图像密钥来源（账本只记来源，从不记密钥）
    case paintCards, imageKey

    var title: String {
        switch self {
        case .cloudAsk: L("Cloud answers")
        case .sensitive: L("Sensitive categories")
        case .enterKey: L("Return key")
        case .launch: L("On launch")
        case .marginPlus: L("Margin text +1")
        case .language: V3.strip("set.language")
        case .speech: V3.strip("set.speech")
        case .liveCaptions: V3.strip("set.live")
        case .smartFix: V3.strip("set.smart")
        case .quietGreeting: V3.strip("set.quiet")
        case .agentAllowOnce: V4.pages("settings.agents.allowonce")
        case .agentShowTask: V4.pages("settings.agents.showtask")
        case .agentDelegation: V4.pages("settings.agents.delegation")
        case .paintCards: V4.pages("set.paint")
        case .imageKey: V4.pages("set.paint.key")
        }
    }

    /// 可取的值（raw）。
    var values: [String] {
        switch self {
        case .cloudAsk: ["on", "own", "off"]
        case .sensitive, .marginPlus: ["on", "off"]
        case .enterKey: ["save", "newline"]
        case .launch: ["record", "keyboard"]
        case .language: ["en", "zh-Hans"]
        case .speech: ["auto", "zh", "en"]
        case .liveCaptions: ["on", "off"]
        case .smartFix, .quietGreeting: ["off", "on"]
        case .agentAllowOnce: ["on", "off"]
        case .agentShowTask: ["off", "on"]
        case .agentDelegation: ["never", "ask"]
        case .paintCards: ["on", "off"]
        case .imageKey: ["builtIn", "own"]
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
        case (.language, "en"): V3.strip("lang.en")
        case (.language, "zh-Hans"): V3.strip("lang.zh")
        case (.speech, "auto"): V3.strip("val.auto")
        case (.speech, "zh"): V3.strip("speech.zh")
        case (.speech, "en"): V3.strip("speech.en")
        case (.liveCaptions, "on"), (.smartFix, "on"), (.quietGreeting, "on"): V3.strip("val.on")
        case (.liveCaptions, "off"), (.smartFix, "off"), (.quietGreeting, "off"): V3.strip("val.off")
        case (.agentAllowOnce, "on"), (.agentShowTask, "on"): V3.strip("val.on")
        case (.agentAllowOnce, "off"), (.agentShowTask, "off"): V3.strip("val.off")
        case (.agentDelegation, "never"): V4.pages("settings.agents.delegation.never")
        case (.agentDelegation, "ask"): V4.pages("settings.agents.delegation.ask")
        case (.paintCards, "on"): V3.strip("val.on")
        case (.paintCards, "off"): V3.strip("val.off")
        case (.imageKey, "builtIn"): V4.pages("set.paint.key.builtin")
        case (.imageKey, "own"): V4.pages("set.paint.key.own")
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
        case (.agentAllowOnce, "on"): V4.pages("settings.agents.allowonce.on")
        case (.agentAllowOnce, "off"): V4.pages("settings.agents.allowonce.off")
        case (.agentShowTask, "on"): V4.pages("settings.agents.showtask.on")
        case (.agentShowTask, "off"): V4.pages("settings.agents.showtask.off")
        case (.agentDelegation, "never"): V4.pages("settings.agents.delegation.never.after")
        case (.agentDelegation, "ask"): V4.pages("settings.agents.delegation.ask.after")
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
        switch key {
        case .language: return LanguageStore.current.rawValue
        case .speech: return SpeechLanguage.choice.rawValue
        case .liveCaptions: return StripPrefs.liveCaptions ? "on" : "off"
        case .smartFix: return StripPrefs.smartFix ? "on" : "off"
        case .quietGreeting: return HiSharedDefaults.store.bool(forKey: "ui.quietGreeting") ? "on" : "off"
        case .agentAllowOnce: return PresenceSettings.shared.allowOnceFromLockScreen ? "on" : "off"
        case .agentShowTask: return PresenceSettings.shared.showTaskOnLockScreen ? "on" : "off"
        case .agentDelegation: return PresenceSettings.shared.delegation == .ask ? "ask" : "never"
        case .paintCards: return CardSettings.paintCards ? "on" : "off"
        case .imageKey: return CardKey.shared.source
        default: break
        }
        guard let s = model?.settings else { return key.values[0] }
        switch key {
        case .language, .speech, .liveCaptions, .smartFix, .quietGreeting, .agentAllowOnce, .agentShowTask, .agentDelegation, .paintCards, .imageKey: return key.values[0]
        case .cloudAsk: switch s.modelSource { case .builtIn: return "on"; case .custom: return "own"; case .local: return "off" }
        case .sensitive: return s.allowSensitive ? "on" : "off"
        case .enterKey: return s.enterKeySaves ? "save" : "newline"
        case .launch: return s.launchToKeyboard ? "keyboard" : "record"
        case .marginPlus: return s.marginPlus ? "on" : "off"
        }
    }

    /// 只写值，不留痕（撤销用）。
    private func apply(_ key: SettingKey, _ value: String) {
        switch key {
        case .language: LanguageModel.shared.set(AppLanguage(rawValue: value) ?? .en); return
        case .speech: SpeechLanguage.apply(SpeechLanguage.Choice(rawValue: value) ?? .auto); return
        case .liveCaptions: StripPrefs.liveCaptions = value == "on"; return
        case .smartFix: StripPrefs.smartFix = value == "on"; return
        case .quietGreeting: HiSharedDefaults.store.set(value == "on", forKey: "ui.quietGreeting"); return
        case .agentAllowOnce: PresenceSettings.shared.allowOnceFromLockScreen = value == "on"; PresenceBridge.shared.settingsChanged(); return
        case .agentShowTask: PresenceSettings.shared.showTaskOnLockScreen = value == "on"; PresenceBridge.shared.settingsChanged(); return
        case .agentDelegation: PresenceSettings.shared.delegation = value == "ask" ? .ask : .never; return
        case .paintCards:
            CardSettings.paintCards = value == "on"
            CardWiring.live?.paintSwitchChanged(on: value == "on")
            return
        case .imageKey:
            // Only "back to the built-in key" can be applied; an own key comes from the key drawer (`recordImageKeyReplaced`).
            if value == "builtIn" { CardKey.shared.useBuiltIn(); CardWiring.live?.reload() }
            return
        default: break
        }
        guard let model else { return }
        let s = model.settings
        switch key {
        case .cloudAsk: s.modelSource = value == "own" ? .custom : value == "off" ? .local : .builtIn
        case .sensitive: s.allowSensitive = value == "on"
        case .enterKey: s.enterKeySaves = value == "save"
        case .launch: s.launchToKeyboard = value == "keyboard"
        case .marginPlus: s.marginPlus = value == "on"
        case .language, .speech, .liveCaptions, .smartFix, .quietGreeting, .agentAllowOnce, .agentShowTask, .agentDelegation, .paintCards, .imageKey: break
        }
        if key == .cloudAsk || key == .sensitive { model.rebuildBrain() }
    }

    /// 改一个设置并在页内留 SETTING 条。值没变则不留。返回事件 id。
    @discardableResult
    func change(_ key: SettingKey, to value: String, in store: NoteStore? = nil) -> String? {
        guard let model, key.values.contains(value) else { return nil }
        let from = current(key)
        guard from != value else { return nil }
        apply(key, value)
        return (store ?? model.noteStore).recordSetting(key: key.rawValue, from: from, to: value)
    }

    /// The key drawer saved an own key (doc 31 3.5): the SETTING entry says "key replaced" (source builtIn -> own), never the value.
    @discardableResult
    func recordImageKeyReplaced(from: String, in store: NoteStore? = nil) -> String? {
        guard let model else { return nil }
        return (store ?? model.noteStore).recordSetting(key: SettingKey.imageKey.rawValue, from: from, to: "own")
    }

    /// 撤销一条 SETTING：当前值仍是该条写入的值才反向写回（之后又被改过则不动）。
    func undo(eventID: String, key rawKey: String, from: String, to: String, in store: NoteStore? = nil) {
        guard let model, let key = SettingKey(rawValue: rawKey), current(key) == to, canUndo(key: rawKey, to: to, undone: false) else { return }
        apply(key, from)
        (store ?? model.noteStore).markSettingUndone(eventID)
    }

    /// 该条是否还能撤销。
    func canUndo(key rawKey: String, to: String, undone: Bool) -> Bool {
        guard !undone, let key = SettingKey(rawValue: rawKey) else { return false }
        if key == .imageKey && to == "builtIn" { return false }       // the own key was deleted: nothing to go back to
        return current(key) == to
    }
}

/// Live captions / Smart fix 的存取：唯一数据源是引擎读取的 `HiSettings`（`speech.liveCaptions` / `speech.smartFix`）。
/// 没有 `model`（预览 / 夹具）时落回同一组键，保持一致。
@MainActor
enum StripPrefs {
    private static var settings: HiSettings? { SettingsLedger.shared.model?.settings }
    static var liveCaptions: Bool {
        get { settings?.liveCaptions ?? HiSharedDefaults.store.object(forKey: "speech.liveCaptions") as? Bool ?? true }
        set { if let settings { settings.liveCaptions = newValue } else { HiSharedDefaults.store.set(newValue, forKey: "speech.liveCaptions") } }
    }
    static var smartFix: Bool {
        get { settings?.smartFix ?? HiSharedDefaults.store.bool(forKey: "speech.smartFix") }
        set { if let settings { settings.smartFix = newValue } else { HiSharedDefaults.store.set(newValue, forKey: "speech.smartFix") } }
    }
}
