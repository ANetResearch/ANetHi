import Foundation
import Observation
import os

// UX v3 §10：界面语言 = 自管 lproj Bundle 查表 + SwiftUI 环境 locale。默认 `en`，与系统语言无关；绝不写 `AppleLanguages`。
// 单一来源：App Group `ui.language`。App / Widgets / Share 读同一份，所以扩展随 App 内选择变化。

/// App Group 的共享 UserDefaults（语言、语音语言、问候状态都放这里）。测试可用 `useForTesting` 换成临时域。
public enum HiSharedDefaults {
    public static let groupID = "group.chat.anet.hi"
    /// `UserDefaults` 本身线程安全，但未标 Sendable；用盒子过 Swift 6 检查。
    private struct Box: @unchecked Sendable { let defaults: UserDefaults? }
    private static let override = OSAllocatedUnfairLock<Box>(initialState: Box(defaults: nil))
    private static let group = Box(defaults: UserDefaults(suiteName: groupID))

    public static var store: UserDefaults {
        override.withLock { $0 }.defaults ?? group.defaults ?? .standard
    }

    /// 仅测试：传 nil 还原。
    public static func useForTesting(_ defaults: UserDefaults?) { let b = Box(defaults: defaults); override.withLock { $0 = b } }
}

public enum AppLanguage: String, CaseIterable, Sendable, Codable {
    case en
    case zhHans = "zh-Hans"

    /// `.lproj` 目录名。
    public var lproj: String { rawValue }
    public var isChinese: Bool { self == .zhHans }
    /// 各用本语言书写，不翻译。
    public var displayName: String { self == .en ? "English" : "简体中文" }
    public var other: AppLanguage { self == .en ? .zhHans : .en }

    /// 语言取所选；区域 / 日历 / 12-24 小时仍取自系统（选英文不会让时间格式变美式）。
    public var locale: Locale {
        var c = Locale.Components(locale: .autoupdatingCurrent)
        c.languageComponents = Locale.Language.Components(
            languageCode: self == .en ? "en" : "zh",
            script: self == .zhHans ? "Hans" : nil,
            region: nil)
        return Locale(components: c)
    }
}

/// 持久化的选择（不可观察；要驱动 UI 刷新请读 `LanguageModel.shared.current`）。
public enum LanguageStore {
    public static let key = "ui.language"
    /// 默认 `.en`，不看系统语言（UX v3 P11）。
    public static var current: AppLanguage {
        get { HiSharedDefaults.store.string(forKey: key).flatMap(AppLanguage.init(rawValue:)) ?? .en }
        set { HiSharedDefaults.store.set(newValue.rawValue, forKey: key) }
    }
}

/// 可观察的语言入口。与规格草图的差别：不绑 `@MainActor`、读写都走 `LanguageStore`（永远取最新，扩展进程里也对），
/// 但读 `current` 会向 Observation 登记依赖——所以任何在 SwiftUI `body` 里取串的辅助函数（`nL`/`hiL`/…）
/// 都会在切换语言时让该视图重算，整个现有界面无需 `.id(language)` 重建就能实时换语言。
public final class LanguageModel: Observable, @unchecked Sendable {
    public static let shared = LanguageModel()
    private let registrar = ObservationRegistrar()
    private init() {}

    public var current: AppLanguage {
        registrar.access(self, keyPath: \.current)
        return LanguageStore.current
    }

    /// 切换并通知：写 App Group、重置 Bundle 缓存、发 `.appLanguageChanged`（小组件 / 控件 / 通知类别据此刷新）。
    public func set(_ language: AppLanguage) {
        guard language != LanguageStore.current else { return }
        registrar.withMutation(of: self, keyPath: \.current) { LanguageStore.current = language }
        Bundle.resetLanguageCache()
        NotificationCenter.default.post(name: .appLanguageChanged, object: nil)
    }

    /// 存储被外部改写（`-HiLang`、测试）后，让观察者重算。
    public func refresh() {
        registrar.withMutation(of: self, keyPath: \.current) {}
        NotificationCenter.default.post(name: .appLanguageChanged, object: nil)
    }
}

public extension Notification.Name {
    static let appLanguageChanged = Notification.Name("chat.anet.hi.languageChanged")
}

extension Bundle {
    /// HiCore's own resource bundle, by a name of its own: a test target with resources has a `Bundle.module` of its own, which
    /// shadows HiCore's in the tests (`AppLanguageTests` reads HiCore's catalog).
    static var hiCoreResources: Bundle { .module }
}

public extension Bundle {
    /// 当前所选语言的 `.lproj` 子 Bundle。只含一种语言，所以不会选错；缺 key 时返回 key 本身（= 英文源文案）。
    var hi: Bundle { hi(for: LanguageModel.shared.current) }

    func hi(for language: AppLanguage) -> Bundle {
        Self.langCache.withLock { c in
            let k = "\(bundleURL.path)#\(language.rawValue)"
            if let b = c[k] { return b }
            let b = path(forResource: language.lproj, ofType: "lproj").flatMap(Bundle.init(path:)) ?? Self.emptyBundle
            c[k] = b
            return b
        }
    }

    static func resetLanguageCache() { langCache.withLock { $0.removeAll() } }

    private static let langCache = OSAllocatedUnfairLock<[String: Bundle]>(initialState: [:])
    /// 没有对应 lproj 时用：什么资源都没有 → 查表落到 key（英文）。不退回 `self`，否则会按系统语言选串。
    private static let emptyBundle: Bundle = {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("anethi-empty-\(ProcessInfo.processInfo.processIdentifier).bundle", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return Bundle(url: url) ?? .main
    }()
}

public extension Locale {
    /// 当前界面语言对应的 Locale（日期 / 数字格式一律 `.locale(.hi)`，新代码里不用 `Locale.current`）。
    static var hi: Locale { LanguageModel.shared.current.locale }
}
