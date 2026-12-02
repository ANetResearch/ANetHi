import Foundation
#if canImport(UIKit)
import UIKit
#endif

/// UX v3 §10.5：语音识别语言，与界面语言解耦。存 App Group：`speech.language`（zh-CN / en-US）+ `speech.language.mode`（auto / manual）。
public enum SpeechLanguage: String, CaseIterable, Sendable {
    case zhCN = "zh-CN"
    case enUS = "en-US"

    public var locale: Locale { Locale(identifier: rawValue) }
    /// `中` / `EN`（录音中的语言 chip）。
    public var chipGlyph: String { self == .zhCN ? "中" : "EN" }
    /// 各用本语言书写。
    public var displayName: String { self == .zhCN ? "中文" : "English" }
    public var toggled: SpeechLanguage { self == .zhCN ? .enUS : .zhCN }

    public enum Mode: String, Sendable { case auto, manual }

    /// 设置页的三态循环：Auto -> 中文 -> English -> Auto。
    public enum Choice: String, CaseIterable, Sendable {
        case auto, zh, en
        public var next: Choice { switch self { case .auto: .zh; case .zh: .en; case .en: .auto } }
    }

    static let languageKey = "speech.language"
    static let modeKey = "speech.language.mode"

    // MARK: 推断（纯函数，可测）

    /// 键盘 / 系统语言 / 首选语言里出现任何 `zh*` -> 中文，否则英文。
    public static func infer(keyboards: [String], systemLanguages: [String], preferred: [String]) -> SpeechLanguage {
        let all = (keyboards + systemLanguages + preferred).map { $0.lowercased() }
        return all.contains { $0.hasPrefix("zh") } ? .zhCN : .enUS
    }

    /// 从**系统**语言与键盘推断（不看界面语言）。我们不写 `AppleLanguages`，所以 `preferredLanguages` 仍是真系统值。
    @MainActor public static func inferInitial() -> SpeechLanguage {
        #if canImport(UIKit) && !os(macOS)
        let kb = UITextInputMode.activeInputModes.compactMap { $0.primaryLanguage }
        #else
        let kb: [String] = []
        #endif
        let sys = Locale.Language.systemLanguages.compactMap { $0.languageCode?.identifier }
        return infer(keyboards: kb, systemLanguages: sys, preferred: Locale.preferredLanguages)
    }

    // MARK: 存取

    private static var defaults: UserDefaults { HiSharedDefaults.store }

    /// 未存过时回 nil。
    public static var stored: SpeechLanguage? { defaults.string(forKey: languageKey).flatMap(SpeechLanguage.init(rawValue:)) }
    public static var mode: Mode { defaults.string(forKey: modeKey).flatMap(Mode.init(rawValue:)) ?? .auto }

    /// 当前识别语言（`Transcriber` / `LiveSpeech` / Show & Tell 都读它）。未初始化时按英文。
    public static var current: SpeechLanguage { stored ?? .enUS }

    /// 首次启动、引导之前调用一次：没存过就推断并持久化（之后是稳定偏好）。
    @MainActor public static func bootstrapIfNeeded() {
        guard stored == nil else { return }
        defaults.set(inferInitial().rawValue, forKey: languageKey)
        defaults.set(Mode.auto.rawValue, forKey: modeKey)
    }

    /// 用户明确选择（录音 chip / 设置）：模式变 manual。
    public static func setManual(_ l: SpeechLanguage) {
        defaults.set(l.rawValue, forKey: languageKey)
        defaults.set(Mode.manual.rawValue, forKey: modeKey)
    }

    /// 设置页当前显示的选项。
    public static var choice: Choice {
        if mode == .auto { return .auto }
        return current == .zhCN ? .zh : .en
    }

    /// 设置页选择。`auto` 重新推断（保留一份稳定偏好）。
    @MainActor public static func apply(_ c: Choice) {
        switch c {
        case .auto:
            defaults.set(inferInitial().rawValue, forKey: languageKey)
            defaults.set(Mode.auto.rawValue, forKey: modeKey)
        case .zh: setManual(.zhCN)
        case .en: setManual(.enUS)
        }
    }
}
