import HiCore
import SwiftUI

/// UX v3 §5.2：默认意图的预测。规则在 `HiCore.IntentRules`（已单测）；这里接上 `NoteFormat.looksLikeCommand` 与「有没有代理」。
enum IntentPredictor {
    @MainActor static func predict(_ text: String, session: NoteSession) -> SendIntent {
        switch IntentRules.predict(text, hasAgent: session.isPaired, looksLikeCommand: { NoteFormat.looksLikeCommand($0) }) {
        case .keep: .keep
        case .ask: .ask
        case .handOver: .handOver
        }
    }
}

extension NoteSession {
    /// 输入变化时更新选中的意图：用户手动选过就不动；输入清空 -> 复位（手动选择在清空时失效）。
    func updatePredictedIntent() {
        if trimmedDraft.isEmpty {
            if attachments.isEmpty { intent = .keep; intentIsManual = false }
            return
        }
        guard !intentIsManual else { return }
        intent = IntentPredictor.predict(trimmedDraft, session: self)
    }

    /// 发送并做「起飞」交接动画（§5.5）。Return 与箭头都走这里：发出的永远是意图行里选中的那个词。
    func sendWithLift() {
        let text = trimmedDraft
        if !text.isEmpty { composer.lift = ComposerState.Lift(text: text) }
        Task { await send() }
    }

    /// 录音中的 `中 / EN` 芯片：记为手动偏好，并在同一路音频上换分析器。
    func switchSpeechLanguage() {
        let new = model.voice.recordingLanguage.toggled
        SpeechLanguage.setManual(new)
        Task { await model.voice.switchLanguage(to: new) }
    }

    /// 「Fixed N terms.」的 Undo：原文在 `contentText`，纠错后的在 `userText`。
    func undoTranscriptFix(_ id: String) {
        guard var m = (try? store.vault.get(id: id)) ?? nil, let raw = m.contentText, m.userText != raw else { return }
        m.userText = raw
        try? store.vault.upsert(m)
        store.refresh(days: [m.capturedAt])
    }
}
