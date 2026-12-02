import HiCore
import HiDesign
import SwiftUI
import UIKit

/// 瞬时的 Hi 一行（评审修复）：`session.notice`（保存失败 / 没有可粘贴 / 麦克风被拒 / 相机不可用…，约 3.5 s 后自动消失）
/// 与「Kept your voice note. Undo」（`session.voiceUndo`，5 s）。置顶在输入区上方，无框，只有文字与一个文字动作。
struct SessionLine: View {
    let session: NoteSession
    @Environment(\.dynamicTypeSize) private var dts
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let _ = LanguageModel.shared.current
        Group {
            if let u = session.voiceUndo {
                row(V3.thread("kept.voice.undo"), action: V3.thread("action.undo")) { session.undoVoice() }
                    .id("voice-" + u.id)
            } else if let n = session.notice {
                row(text(n), action: n == .micDenied ? V3.thread("perm.open") : nil) {
                    if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                }
                .id("notice-" + text(n))
            }
        }
        .transition(.opacity)
        .animation(reduceMotion ? nil : Motion.smoothOut(Motion.fast), value: session.notice)
        .animation(reduceMotion ? nil : Motion.smoothOut(Motion.fast), value: session.voiceUndo)
        .onChange(of: session.notice) { _, n in if let n { UIAccessibility.post(notification: .announcement, argument: text(n)) } }
        .onChange(of: session.voiceUndo?.id) { _, id in if id != nil { UIAccessibility.post(notification: .announcement, argument: V3.thread("kept.voice.undo")) } }
        .padding(.horizontal, ConversationTokens.sideMargin(dts))
    }

    private func text(_ n: SessionNotice) -> String {
        if case .text(let s) = n { return s }
        return n.threadKey.map(V3.thread) ?? ""
    }

    private func row(_ line: String, action: String?, perform: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(verbatim: line).conversationText(.hi).fixedSize(horizontal: false, vertical: true)
            if let action { TextAction(action, action: perform) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 8)
        .accessibilityElement(children: .combine)
    }
}
