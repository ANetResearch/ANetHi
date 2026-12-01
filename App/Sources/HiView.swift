import HiCore
import HiDesign
import SwiftUI
import UIKit

/// 首页：Hi。打开即可输入（快速文字的主路径）。左上 Memory，右上 Activity。
struct HiView: View {
    @Environment(AppModel.self) private var model
    @State private var text = ""
    @State private var mode: AppModel.Mode = .auto
    @State private var outcome: AppModel.Outcome?
    @State private var busy = false
    @State private var askQuestion: String?
    @State private var shakes = 0
    @FocusState private var focused: Bool

    private var canSend: Bool { !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        @Bindable var model = model
        NavigationStack {
            VStack(alignment: .leading, spacing: 0) {
                topBar
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        header.padding(.top, 8)
                        input.padding(.top, 20)
                        captureRow.padding(.top, 12)
                        if let outcome, case .executeDraft = outcome {
                            outcomeCard(outcome).padding(.top, 16).transition(.blurFade(dy: 8))
                        }
                        if model.voice.isRecording { recordingBanner.padding(.top, 16).transition(.blurFade(dy: 8)) }
                        if model.showTell.isRecording { showTellBanner.padding(.top, 16).transition(.blurFade(dy: 8)) }
                    }
                    .padding(.horizontal, 20)
                }
                .scrollBounceBehavior(.basedOnSize)
                .scrollDismissesKeyboard(.interactively)
                // 键盘弹起时收起页脚，给采集按钮让位（小屏机型上会被裁）。
                if !focused { footer.transition(.blurFade(dy: 4)) }
            }
            .background(Color.sh.background)
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(isPresented: $model.showMemory) { MemoryView() }
            .navigationDestination(isPresented: $model.showActivity) { ActivityView() }
            .sheet(item: Binding(get: { askQuestion.map(AskItem.init) }, set: { askQuestion = $0?.q })) { a in
                AskSheet(question: a.q).shSheet()
            }
        }
        .shToaster(model.toaster)
        .motion(Motion.smoothOut(Motion.medium), value: model.voice.isRecording)
        .motion(Motion.smoothOut(Motion.medium), value: model.showTell.isRecording)
        .motion(Motion.smoothOut(Motion.medium), value: outcome)
        .motion(value: focused)
        .onAppear {
            #if DEBUG
            if let q = model.debugAsk { askQuestion = q; return }
            if ProcessInfo.processInfo.arguments.contains("-HiRoute") { return }
            #endif
            focused = true
        }
        .onChange(of: model.focusInputToken) { _, _ in focused = true }
        .onChange(of: model.lastError) { _, e in if e != nil { shakes += 1 } }
    }

    // MARK: 区块

    private var topBar: some View {
        HStack {
            Button { model.showMemory = true } label: { Icon(.memory, size: 20) }
                .buttonStyle(.sh(.ghost, size: .icon)).accessibilityLabel("Memory")
            Spacer()
            Button { model.showActivity = true } label: { Icon(.activity, size: 20) }
                .buttonStyle(.sh(.ghost, size: .icon)).accessibilityLabel("Activity")
        }
        .padding(.horizontal, 8).frame(minHeight: 52)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Image("AnetSmile").resizable().scaledToFit().frame(width: 28, height: 28)
                .accessibilityLabel("ANet")
                .padding(.bottom, 4)
            Text("Hi.").font(.sh(.xl4, .bold)).tracking(-1.5).foregroundStyle(Color.sh.foreground)
            Text("What's on your mind?").font(.sh(.xl)).foregroundStyle(Color.sh.mutedForeground)
        }
    }

    private var input: some View {
        VStack(alignment: .leading, spacing: 12) {
            ShInput("Tell me anything…", text: $text, axis: .vertical, lines: 1...8, invalid: shakes > 0 && model.lastError != nil, focus: $focused)
                .submitLabel(.send)
                .onSubmit(send)
                .shake(trigger: shakes)
            HStack(spacing: 12) {
                ShTabs(selection: $mode, items: AppModel.Mode.allCases.map { .init($0, $0.rawValue) })
                    .frame(maxWidth: 280)
                Spacer(minLength: 0)
                Button(action: send) {
                    MorphIcon(busy ? .loaderCircle : .arrowUp, size: 18, spring: .snappy).spinning(busy)
                }
                .buttonStyle(.sh(.default, size: .icon))
                .disabled(!canSend && !busy)
                .accessibilityLabel("发送")
            }
        }
    }

    private var captureRow: some View {
        HStack(spacing: 8) {
            CaptureTile(icon: model.voice.isRecording ? .stop : .mic, label: model.voice.isRecording ? "停止" : "录音", active: model.voice.isRecording) {
                Task {
                    if model.voice.isRecording { await model.voice.stop() }
                    else {
                        do { try await model.voice.start(entry: .hiInput, vault: model.vault) }
                        catch { model.lastError = "\(error)" }
                    }
                }
            }
            CaptureTile(icon: model.showTell.isRecording ? .stop : .screenShare, label: "Show & Tell", active: model.showTell.isRecording) {
                if model.showTell.isRecording { model.showTell.stop() } else { model.showTell.start(vault: model.vault) }
            }
            CaptureTile(icon: .camera, label: "拍照") { model.toaster.show(.init("拍照正在开发", kind: .info)) }
            CaptureTile(icon: .clipboardPaste, label: "粘贴") {
                guard let s = UIPasteboard.general.string, !s.isEmpty else { model.toaster.show(.init("剪贴板里没有文字", kind: .info)); return }
                model.remember(s, entry: .hiInput)
                model.toaster.show(.init("已记住", detail: String(s.prefix(40)), kind: .success))
            }
        }
    }

    private var recordingBanner: some View {
        HStack(spacing: 12) {
            PulseDot()
            VStack(alignment: .leading, spacing: 2) {
                Text("正在录音").font(.sh(.sm, .medium))
                if let s = model.voice.startedAt { Text(s, style: .timer).font(.shMono(.xs)).monospacedDigit().foregroundStyle(Color.sh.mutedForeground) }
            }
            Spacer()
            Button("停止") { Task { await model.voice.stop() } }.buttonStyle(.sh(.outline, size: .sm))
        }
        .shCard(padding: 12)
    }

    private var showTellBanner: some View {
        HStack(spacing: 12) {
            PulseDot()
            VStack(alignment: .leading, spacing: 2) {
                Text("Show & Tell 录制中").font(.sh(.sm, .medium))
                Text("切到任意 App，边看边说").font(.sh(.xs)).foregroundStyle(Color.sh.mutedForeground)
            }
            Spacer()
            if let s = model.showTell.startedAt { Text(s, style: .timer).font(.shMono(.xs)).monospacedDigit().foregroundStyle(Color.sh.mutedForeground) }
            Button("结束") { model.showTell.stop() }.buttonStyle(.sh(.outline, size: .sm))
        }
        .shCard(padding: 12)
    }

    @ViewBuilder
    private func outcomeCard(_ o: AppModel.Outcome) -> some View {
        if case .executeDraft(let task, let target) = o {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    Icon(.zap, size: 16)
                    Text("要交给 Agent 执行吗？").font(.sh(.sm, .semibold))
                }
                Text(task).font(.sh(.sm)).foregroundStyle(Color.sh.foreground)
                Text("执行方：\(target ?? "自动选择") · 网络未配对，已先存为记忆")
                    .font(.sh(.xs)).foregroundStyle(Color.sh.mutedForeground)
                HStack(spacing: 8) {
                    Button("发送") {}.buttonStyle(.sh(.default, size: .sm)).disabled(true)
                    Button("只记住") {
                        Motion.animate(Motion.smoothOut(Motion.medium)) { outcome = nil }
                        model.toaster.show(.init("已记住", detail: String(task.prefix(40)), kind: .success))
                    }.buttonStyle(.sh(.outline, size: .sm))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .shCard()
        }
    }

    private var footer: some View {
        HStack(spacing: 8) {
            ShBadge("Network not paired yet", icon: .wifiOff, variant: .outline)
            Spacer()
        }
        .overlay(alignment: .trailing) {
            if let e = model.lastError {
                Button { model.lastError = nil } label: { Text(e).font(.sh(.xs)).foregroundStyle(Color.sh.destructive).lineLimit(2) }
                    .buttonStyle(.plain).frame(maxWidth: 200, alignment: .trailing)
                    .transition(.opacity)
            }
        }
        .padding(.horizontal, 20).padding(.vertical, 12)
        .motion(value: model.lastError)
    }

    private func send() {
        let t = text
        guard !t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !busy else { return }
        busy = true
        Task {
            let o = await model.submit(t, mode: mode)
            busy = false
            switch o {
            case .asking(let q): askQuestion = q
            case .remembered(let s):
                if !s.isEmpty { model.toaster.show(.init("已记住", detail: String(s.prefix(40)), kind: .success)) }
            case .executeDraft: Motion.animate(Motion.smoothOut(Motion.medium)) { outcome = o }
            }
            text = ""
            if model.lastError != nil { shakes += 1 }
        }
    }
}

private struct AskItem: Identifiable { let q: String; var id: String { q } }

/// 采集入口：icon 在上、文字在下的 outline 方块。录音/录屏中变为品牌红。
struct CaptureTile: View {
    let icon: LucideIcon
    let label: String
    var active = false
    let action: () -> Void
    var body: some View {
        Button { Haptics.tap(); action() } label: {
            VStack(spacing: 6) {
                MorphIcon(icon, size: 20).foregroundStyle(active ? Color.sh.brand : Color.sh.foreground)
                Text(label).font(.sh(.xs, .medium)).foregroundStyle(active ? Color.sh.brand : Color.sh.mutedForeground).lineLimit(1).minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity, minHeight: 64)
        }
        .buttonStyle(TileStyle(active: active))
        .accessibilityLabel(label)
    }
}

private struct TileStyle: ButtonStyle {
    let active: Bool
    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: ShRadius.lg, style: .continuous)
        configuration.label
            .background(configuration.isPressed ? Color.sh.accent : Color.clear, in: shape)
            .overlay(shape.strokeBorder(active ? Color.sh.brand.opacity(0.6) : Color.sh.border))
            .contentShape(shape)
            .motion(Motion.smoothOut(Motion.fast), value: configuration.isPressed)
    }
}
