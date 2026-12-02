import Foundation
import Observation
import Testing
@testable import HiCore

final class Flag: @unchecked Sendable { var value = false }

/// 每个测试用独立的临时 UserDefaults 域替换 App Group 存储，结束后还原。
private let testDefaultsLock = NSLock()
func withTestDefaults<T>(_ body: () throws -> T) rethrows -> T {
    // 存储是进程级的：不同套件并行时互相抢占，所以全程加锁。
    testDefaultsLock.lock(); defer { testDefaultsLock.unlock() }
    let name = "hi-test-\(UUID().uuidString)"
    let d = UserDefaults(suiteName: name)!
    HiSharedDefaults.useForTesting(d)
    defer { HiSharedDefaults.useForTesting(nil); d.removePersistentDomain(forName: name) }
    return try body()
}

@Suite(.serialized) struct AppLanguageTests {
    @Test func defaultsToEnglishRegardlessOfSystem() {
        withTestDefaults {
            #expect(LanguageStore.current == .en)
            #expect(LanguageModel.shared.current == .en)
        }
    }

    @Test func switchPersistsAndIsLive() {
        withTestDefaults {
            let fired = Flag()
            withObservationTracking { _ = LanguageModel.shared.current } onChange: { fired.value = true }
            LanguageModel.shared.set(.zhHans)
            #expect(fired.value)                                              // 观察者被通知 -> 视图 / 辅助函数实时重算
            #expect(LanguageStore.current == .zhHans)
            #expect(HiSharedDefaults.store.string(forKey: "ui.language") == "zh-Hans")
            LanguageModel.shared.set(.en)
            #expect(LanguageModel.shared.current == .en)
        }
    }

    @Test func switchPostsNotification() {
        withTestDefaults {
            let got = Flag()
            let t = NotificationCenter.default.addObserver(forName: .appLanguageChanged, object: nil, queue: nil) { _ in got.value = true }
            defer { NotificationCenter.default.removeObserver(t) }
            LanguageModel.shared.set(.zhHans)
            #expect(got.value)
            LanguageModel.shared.set(.en)
        }
    }

    @Test func localeLanguageFollowsSelection() {
        #expect(AppLanguage.en.locale.language.languageCode?.identifier == "en")
        #expect(AppLanguage.zhHans.locale.language.languageCode?.identifier == "zh")
        #expect(AppLanguage.zhHans.locale.language.script?.identifier == "Hans")
        #expect(AppLanguage.en.displayName == "English" && AppLanguage.zhHans.displayName == "简体中文")
    }

    /// 自管 lproj 查表：同一 key 在两种语言取到不同文案，与系统语言无关；缺 key 返回 key（英文源）。
    @Test func bundleLookupSwitchesLanguage() {
        withTestDefaults {
            let b = Bundle.module
            LanguageModel.shared.set(.en)
            let en = String(localized: "File", bundle: b.hi, locale: .hi)
            LanguageModel.shared.set(.zhHans)
            let zh = String(localized: "File", bundle: b.hi, locale: .hi)
            #expect(en == "File")
            #expect(zh == "文件")
            #expect(String(localized: "no such key xyz", bundle: b.hi, locale: .hi) == "no such key xyz")
            LanguageModel.shared.set(.en)
        }
    }

    @Test func missingLprojFallsBackToSourceNotSystemLanguage() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("empty-\(UUID().uuidString).bundle")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let b = Bundle(url: dir)!
        #expect(b.hi(for: .zhHans).localizedString(forKey: "Hello", value: nil, table: nil) == "Hello")
        #expect(b.hi(for: .en).localizedString(forKey: "Hello", value: nil, table: nil) == "Hello")
    }
}

@Suite(.serialized) struct SpeechLanguageTests {
    @Test func inferFromKeyboardsSystemOrPreferred() {
        #expect(SpeechLanguage.infer(keyboards: ["en-US", "zh-Hans"], systemLanguages: ["en"], preferred: ["en-US"]) == .zhCN)
        #expect(SpeechLanguage.infer(keyboards: ["en-US"], systemLanguages: ["zh"], preferred: []) == .zhCN)
        #expect(SpeechLanguage.infer(keyboards: [], systemLanguages: [], preferred: ["zh-Hans-CN"]) == .zhCN)
        #expect(SpeechLanguage.infer(keyboards: ["en-US", "emoji"], systemLanguages: ["en"], preferred: ["en-US", "fr-FR"]) == .enUS)
    }

    @Test func independentOfUILanguage() {
        withTestDefaults {
            LanguageModel.shared.set(.en)
            SpeechLanguage.setManual(.zhCN)
            #expect(SpeechLanguage.current == .zhCN)         // UI 英文，语音中文
            LanguageModel.shared.set(.zhHans)
            SpeechLanguage.setManual(.enUS)
            #expect(SpeechLanguage.current == .enUS)         // UI 中文，语音英文
            LanguageModel.shared.set(.en)
        }
    }

    @Test func modeAndChoice() {
        withTestDefaults {
            #expect(SpeechLanguage.stored == nil)
            #expect(SpeechLanguage.mode == .auto)
            SpeechLanguage.setManual(.zhCN)
            #expect(SpeechLanguage.mode == .manual && SpeechLanguage.choice == .zh)
            SpeechLanguage.setManual(.enUS)
            #expect(SpeechLanguage.choice == .en)
            #expect(SpeechLanguage.Choice.auto.next == .zh && SpeechLanguage.Choice.zh.next == .en && SpeechLanguage.Choice.en.next == .auto)
            #expect(SpeechLanguage.zhCN.toggled == .enUS && SpeechLanguage.enUS.chipGlyph == "EN" && SpeechLanguage.zhCN.chipGlyph == "中")
        }
    }
}

@Suite struct HeroStepTests {
    @Test func englishBoundaries() {
        #expect(HeroStep.of(String(repeating: "a", count: 60), .en) == .one)
        #expect(HeroStep.of(String(repeating: "a", count: 61), .en) == .two)
        #expect(HeroStep.of(String(repeating: "a", count: 110), .en) == .two)
        #expect(HeroStep.of(String(repeating: "a", count: 111), .en) == .three)
    }

    @Test func chineseBoundaries() {
        #expect(HeroStep.of(String(repeating: "字", count: 28), .zhHans) == .one)
        #expect(HeroStep.of(String(repeating: "字", count: 29), .zhHans) == .two)
        #expect(HeroStep.of(String(repeating: "字", count: 52), .zhHans) == .two)
        #expect(HeroStep.of(String(repeating: "字", count: 53), .zhHans) == .three)
    }

    @Test func stepsAreOrdered() {
        #expect(HeroStep.one < .two && HeroStep.two < .three)
    }
}
