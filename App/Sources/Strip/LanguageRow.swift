import HiCore
import HiDesign
import SwiftUI

/// 设置里「会循环的一行」：左标签、右当前值；点一下切到下一个值（220 ms 交叉淡入），并写一条 SETTING 条（可在便笺里撤销）。
/// 语言行也是它（`key == .language`）：切换立即生效，不重启、不重建页面（§10.2）。
struct CycleRow: View {
    let session: NoteSession
    let key: SettingKey
    /// 已写入的提示（行下一行 `Written on the note. Undo`）。
    @Binding var written: SettingsPage.Written?
    @Environment(\.conversationReduceMotion) private var reduce

    var body: some View {
        let _ = LanguageModel.shared.current
        let value = SettingsLedger.shared.current(key)
        VStack(alignment: .leading, spacing: 0) {
            SentenceRow(key.title, value: display(value), style: .setting, rule: false) { cycle(value) }
                .contentTransition(.opacity)
                .animation(reduce ? nil : .easeInOut(duration: 0.22), value: value)
            if key == .language && LanguageStore.current == .zhHans {
                Text(verbatim: V3.strip("lang.sys.note")).conversationText(.caption)
                    .fixedSize(horizontal: false, vertical: true).padding(.bottom, 10)
            }
            if let w = written, w.key == key {
                HStack(spacing: 12) {
                    Text(verbatim: V3.strip("set.written")).conversationText(.caption)
                    TextAction(V3.thread("action.undo"), secondary: true) {
                        SettingsLedger.shared.undo(eventID: w.eventID, key: key.rawValue, from: w.from, to: w.to, in: session.store)
                        written = nil
                    }
                }
                .padding(.bottom, 6)
                .transition(.opacity)
            }
            HairlineRule()
        }
    }

    /// `Auto · 中文`
    private func display(_ v: String) -> String {
        if key == .speech && v == "auto" {
            return V3.format("set.speech.auto", .strip, SpeechLanguage.current == .zhCN ? V3.strip("speech.zh") : V3.strip("speech.en"))
        }
        return key.valueName(v)
    }

    private func cycle(_ current: String) {
        var values = key.values
        if key == .cloudAsk, current != "own" { values.removeAll { $0 == "own" } }   // 「自带密钥」只在已选时出现，不被点一下选中
        let i = values.firstIndex(of: current) ?? 0
        let next = values[(i + 1) % values.count]
        let from = current
        SettingsLedger.shared.model = session.model
        guard let id = SettingsLedger.shared.change(key, to: next, in: session.store) else { return }
        ConversationHaptics.light()
        withAnimation(reduce ? nil : Motion.smoothOut(Motion.fast)) { written = SettingsPage.Written(key: key, eventID: id, from: from, to: next) }
        session.refreshToday()
    }
}
