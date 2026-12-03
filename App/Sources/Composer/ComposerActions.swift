import HiCore
import SwiftUI

extension NoteSession {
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
