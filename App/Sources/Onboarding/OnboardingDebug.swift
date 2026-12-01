#if DEBUG
import HiCore
import HiDesign
import SwiftUI

// 仅 DEBUG：WP5 的预览宿主（不依赖 WP3 的主屏）。
//   -HiRoute onboarding-gallery -HiGalleryPage setup-1|setup-2|setup-3|setting-undo|perm-{mic,photos,screen,camera,notif}-{ask,denied}
//   -HiRoute index [-HiIndexScroll privacy|permissions|faster|agents|display|deleted|about] [-HiIndexAdvanced]
// 条用和真实流一样的方式渲染：`HiMarginRow`（rail）+ `SetupSlipProvider` 返回的内容，背景是同一根页边线。

enum OnboardingDebug {
    @MainActor static func route() -> AnyView? {
        let a = ProcessInfo.processInfo.arguments
        guard let i = a.firstIndex(of: "-HiRoute"), i + 1 < a.count else { return nil }
        switch a[i + 1] {
        case "onboarding-gallery": return AnyView(OnboardingGalleryView())
        case "index": return AnyView(IndexHost())
        default: return nil
        }
    }
}

private struct IndexHost: View {
    var body: some View { IndexView().background(Color.sh.background) }
}

private func at(_ h: Int, _ m: Int) -> Date {
    Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 2, hour: h, minute: m)) ?? Date()
}

private func markSlip(_ kind: SlipModel.Kind, key: String, state: String, payload: String = "", at date: Date, icon: SourceIcon = .penLine) -> SlipModel {
    SlipModel(id: "mark_\(key)", kind: kind, at: date, title: key, sourceIcon: icon, payload: .mark(.init(key: key, state: state, raw: payload)))
}

struct OnboardingGalleryView: View {
    @Environment(AppModel.self) private var model
    private var page: String {
        let a = ProcessInfo.processInfo.arguments
        guard let i = a.firstIndex(of: "-HiGalleryPage"), i + 1 < a.count else { return "setup-1" }
        return a[i + 1]
    }
    @State private var tick = 0
    @State private var seeded: [SettingEvent] = []

    var body: some View {
        VStack(spacing: 0) {
            Text("ANET HI").hi(.stamp).foregroundStyle(Color.sh.foreground)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.leading, HiNote.gutter).frame(height: 44)
            ScrollView {
                VStack(alignment: .leading, spacing: HiNote.rowGap) {
                    HiDayBreak(date: at(8, 0), count: count) {}
                    ForEach(slips) { s in
                        HiMarginRow(time: s.at, showTime: true, source: SourceIconMap.icon(s.sourceIcon)) {
                            SlipRegistry.shared.content(for: s) ?? AnyView(Text("no provider").hi(.margin))
                        }
                    }
                }
                .padding(.top, 8)
                .hiMarginRule()
            }
            HiRuledLine()
            Text(L("Write, or hold to talk")).hi(.note).foregroundStyle(Color.sh.mutedForeground)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.leading, HiNote.contentX).frame(height: 56)
        }
        .background(Color.sh.background)
        .task { seedSettings() }
        .task(id: tick) { try? await Task.sleep(for: .milliseconds(400)); refreshSeeded(); tick += 1 }
    }

    private var count: Int { slips.count }

    private var slips: [SlipModel] {
        switch page {
        case "setup-1":
            return [markSlip(.setup, key: "welcome", state: "done", at: at(8, 0)),
                    markSlip(.setup, key: "step1", state: "now", at: at(8, 0))]
        case "setup-2":
            return [markSlip(.setup, key: "step1", state: "done", at: at(8, 0)),
                    markSlip(.setup, key: "step2", state: "now", at: at(8, 1))]
        case "setup-3":
            return [markSlip(.setup, key: "step2", state: "done", payload: "off", at: at(8, 1)),
                    markSlip(.setup, key: "step3", state: "now", at: at(9, 40))]
        case "setting-undo":
            return seeded.map { e in
                SlipModel(id: e.id, kind: .setting, at: at(9, 50), title: e.key, sourceIcon: .settings,
                          payload: .setting(.init(key: e.key, from: e.from, to: e.to, undone: e.undone)))
            }
        default:
            // perm-<name>-<ask|denied>
            let parts = page.split(separator: "-").map(String.init)
            guard parts.count == 3, parts[0] == "perm" else { return [] }
            let key = parts[1] == "notif" ? "notifications" : parts[1]
            let state = parts[2] == "ask" ? "needed" : "denied"
            return [markSlip(.permission, key: key, state: state, at: at(9, 55), icon: .lock)]
        }
    }

    /// setting-undo：一条可撤销的，一条已撤销的。
    private func seedSettings() {
        guard page == "setting-undo" else { return }
        let ledger = SettingsLedger.shared
        model.settings.marginPlus = false
        if let id = ledger.change(.marginPlus, to: "on"), let e = (try? model.vault.settingEvent(id: id)) ?? nil {
            ledger.undo(eventID: e.id, key: e.key, from: e.from, to: e.to)
        }
        model.settings.modelSource = .builtIn
        _ = ledger.change(.cloudAsk, to: "off")
        refreshSeeded()
    }

    private func refreshSeeded() {
        guard page == "setting-undo" else { return }
        let day = Calendar.current.startOfDay(for: Date())
        let all = ((try? model.vault.settingEvents(from: day)) ?? []).suffix(2)
        seeded = Array(all)
    }
}

/// SourceIcon → LucideIcon（WP3 有自己的映射；这里只给预览宿主用）。
private enum SourceIconMap {
    static func icon(_ s: SourceIcon) -> LucideIcon {
        switch s {
        case .mic: .mic
        case .image: .image
        case .link: .link
        case .clipboard: .clipboard
        case .camera: .camera
        case .share: .share2
        case .monitorPlay: .monitorPlay
        case .bot: .bot
        case .penLine: .penLine
        case .file: .fileText
        case .search: .search
        case .settings: .sliders
        case .shield: .shieldCheck
        case .lock: .lock
        }
    }
}
#endif
