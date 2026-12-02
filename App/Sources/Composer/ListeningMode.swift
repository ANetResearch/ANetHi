import HiCore
import HiDesign
import SwiftUI

/// UX v3 §5.3：聆听模式的大字区，叠在输入区**上方**（不参与布局，所以线程不会重新排版）。
/// 自上而下：`● Listening.` + `中  EN` 芯片 · 实时大字（底部锚定，只向上长） · 2 pt 电平线。
/// 计时与 `Discard` / `Done` 在输入区那一行（`ComposerZone.listeningRow`），停止键就是 mic 位置上的方块。
struct ListeningMode: View {
    let session: NoteSession
    @State private var announced = ""

    private var voice: VoiceRecorder { session.model.voice }

    var body: some View {
        let status = voice.liveStatus
        let isTell = session.capture == .showAndTell
        VStack(alignment: .leading, spacing: ConversationTokens.captionGap) {
            HStack(alignment: .center, spacing: 8) {
                PulseDotAdapter(size: 6)
                Text(verbatim: V3.composer("listen")).conversationText(.caption)
                    .foregroundStyle(Color.sh.mutedForeground)
                Spacer(minLength: 0)
                if !isTell { chip }
            }
            .padding(.top, 4)

            Group {
                if isTell {
                    EmptyView()
                } else if status == .failed || (status == .off && session.mic.isRecording) {
                    // 实时失败 / 关闭：录音照常，停止后补写。
                    Text(verbatim: V3.composer("listen.fail")).conversationText(.caption)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                } else {
                    LiveTranscriptView(text: voice.liveText, a11yLabel: V3.composer("a11y.live"))
                }
            }
            .frame(maxHeight: .infinity)

            LevelLine(level: { voice.level })
                .opacity(session.mic.isRecording ? 1 : 0.35)
        }
        .padding(.horizontal, ConversationTokens.margin)
        .padding(.bottom, 12)
        .task(id: voice.liveText.committed) { await announceIfSettled() }
    }

    @ViewBuilder private var chip: some View {
        let lang = voice.recordingLanguage
        let other = lang.toggled
        let assets = SpeechAssets.shared
        LangChip(active: lang, otherUsable: assets.isUsable(other),
                 downloadingText: assets.state(other) == .downloading ? V3.composer("listen.dl") : nil,
                 a11yLabel: V3.format("a11y.chip", .composer, V3.composer(lang == .zhCN ? "listen.lang.zh" : "listen.lang.en"))) {
            session.switchSpeechLanguage()
        }
    }

    /// VoiceOver：只在已确认的短语边界播报，去抖 2 s；绝不读易变文字（§9.2）。
    private func announceIfSettled() async {
        let committed = voice.liveText.committed
        guard committed.count > announced.count, committed.hasPrefix(announced) else { return }
        try? await Task.sleep(for: .seconds(2))
        guard !Task.isCancelled else { return }
        let delta = String(committed.dropFirst(announced.count)).trimmingCharacters(in: .whitespacesAndNewlines)
        announced = committed
        if !delta.isEmpty { AccessibilityNotification.Announcement(delta).post() }
    }
}

/// 把页面压到 20%（线程冻结成快照）。线程（WP1）自己已经压暗时，把 `composer.drawsScrims` 设为 false。
struct PageScrim: View {
    let opacity: Double
    var body: some View {
        Color.sh.background.opacity(opacity)
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .onTapGesture {}       // 吃掉点击：线程此刻没有交互
    }
}
