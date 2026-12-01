import HiCore
import SwiftUI

/// 首页：Hi。打开即可输入（快速文字的主路径）。左上 Memory，右上 Activity。
struct HiView: View {
    @Environment(AppModel.self) private var model
    @State private var text = ""
    @State private var mode: AppModel.Mode = .auto
    @State private var outcome: AppModel.Outcome?
    @State private var busy = false
    @State private var askQuestion: String?
    @FocusState private var focused: Bool

    var body: some View {
        @Bindable var model = model
        NavigationStack {
            VStack(alignment: .leading, spacing: 0) {
                Spacer(minLength: 24)
                Text("Hi.")
                    .font(.system(size: 56, weight: .bold, design: .rounded))
                Text("What's on your mind?")
                    .font(.title2.weight(.medium))
                    .foregroundStyle(.secondary)
                    .padding(.bottom, 24)

                input
                captureBar.padding(.top, 14)

                if let outcome { outcomeCard(outcome).padding(.top, 18).transition(.opacity) }
                if model.voice.isRecording { recordingBanner.padding(.top, 18) }
                if model.showTell.isRecording { showTellBanner.padding(.top, 18) }

                Spacer()
                networkStatus
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 12)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { model.showMemory = true } label: { Label("Memory", systemImage: "clock.arrow.circlepath") }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { model.showActivity = true } label: { Label("Activity", systemImage: "bolt.horizontal.circle") }
                }
            }
            .navigationDestination(isPresented: $model.showMemory) { MemoryView() }
            .navigationDestination(isPresented: $model.showActivity) { ActivityView() }
            .sheet(item: Binding(get: { askQuestion.map(AskItem.init) }, set: { askQuestion = $0?.q })) { a in
                AskSheet(question: a.q)
            }
        }
        .onAppear { focused = true }
        .onChange(of: model.focusInputToken) { _, _ in focused = true }
    }

    private var input: some View {
        VStack(alignment: .leading, spacing: 10) {
            TextField("Tell me anything…", text: $text, axis: .vertical)
                .font(.title3)
                .lineLimit(1...8)
                .focused($focused)
                .submitLabel(.send)
                .onSubmit(send)
            HStack {
                Picker("模式", selection: $mode) {
                    ForEach(AppModel.Mode.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 260)
                Spacer()
                if busy { ProgressView() } else {
                    Button(action: send) { Image(systemName: "arrow.up.circle.fill").font(.title) }
                        .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        .padding(16)
        .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 20))
    }

    private var captureBar: some View {
        HStack(spacing: 12) {
            CaptureButton(icon: model.voice.isRecording ? "stop.fill" : "mic.fill", label: model.voice.isRecording ? "停止" : "录音") {
                Task {
                    if model.voice.isRecording { await model.voice.stop() }
                    else {
                        do { try await model.voice.start(entry: .hiInput, vault: model.vault) }
                        catch { model.lastError = "\(error)" }
                    }
                }
            }
            CaptureButton(icon: model.showTell.isRecording ? "stop.fill" : "rectangle.dashed.badge.record", label: "Show & Tell") {
                if model.showTell.isRecording { model.showTell.stop() } else { model.showTell.start(vault: model.vault) }
            }
            CaptureButton(icon: "camera", label: "拍照") { model.lastError = "拍照正在开发" }
            PasteButton(payloadType: String.self) { strings in
                guard let s = strings.first else { return }
                Task { @MainActor in model.remember(s, entry: .hiInput); outcome = .remembered(s) }
            }
            .labelStyle(.iconOnly)
            .buttonBorderShape(.circle)
        }
    }

    private var recordingBanner: some View {
        HStack {
            Image(systemName: "waveform").symbolEffect(.variableColor.iterative)
            Text("正在录音").font(.headline)
            if let s = model.voice.startedAt { Text(s, style: .timer).monospacedDigit() }
            Spacer()
            Button("停止") { Task { await model.voice.stop() } }.buttonStyle(.borderedProminent).tint(.red)
        }
        .padding(14)
        .background(.red.opacity(0.1), in: .rect(cornerRadius: 16))
    }

    private var showTellBanner: some View {
        HStack {
            Image(systemName: "record.circle").foregroundStyle(.red).symbolEffect(.pulse)
            VStack(alignment: .leading) {
                Text("Show & Tell 录制中").font(.headline)
                Text("切到任意 App，边看边说").font(.caption).foregroundStyle(.secondary)
            }
            if let s = model.showTell.startedAt { Text(s, style: .timer).monospacedDigit() }
            Spacer()
            Button("结束") { model.showTell.stop() }.buttonStyle(.borderedProminent).tint(.red)
        }
        .padding(14)
        .background(.red.opacity(0.1), in: .rect(cornerRadius: 16))
    }

    @ViewBuilder
    private func outcomeCard(_ o: AppModel.Outcome) -> some View {
        switch o {
        case .remembered(let s) where !s.isEmpty:
            Label("记住了", systemImage: "checkmark.circle.fill").foregroundStyle(.green).font(.subheadline)
        case .remembered:
            EmptyView()
        case .asking:
            EmptyView()
        case .executeDraft(let task, let target):
            VStack(alignment: .leading, spacing: 8) {
                Label("要交给 Agent 执行吗？", systemImage: "bolt.fill").font(.headline)
                Text(task).font(.subheadline)
                Text("执行方：\(target ?? "自动选择") · 网络未配对，已先存为记忆").font(.caption).foregroundStyle(.secondary)
                HStack {
                    Button("发送") {}.buttonStyle(.borderedProminent).disabled(true)
                    Button("只记住") { withAnimation { outcome = .remembered(task) } }.buttonStyle(.bordered)
                }
            }
            .padding(14)
            .background(.blue.opacity(0.08), in: .rect(cornerRadius: 16))
        }
    }

    private var networkStatus: some View {
        HStack(spacing: 6) {
            Circle().fill(.orange).frame(width: 7, height: 7)
            Text("Network not paired yet").font(.footnote).foregroundStyle(.secondary)
            Spacer()
            if let e = model.lastError {
                Text(e).font(.caption2).foregroundStyle(.red).lineLimit(2)
                    .onTapGesture { model.lastError = nil }
            }
        }
    }

    private func send() {
        let t = text
        guard !t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        busy = true
        Task {
            let o = await model.submit(t, mode: mode)
            busy = false
            if case .asking(let q) = o { askQuestion = q } else { withAnimation { outcome = o } }
            text = ""
            try? await Task.sleep(for: .seconds(4))
            if case .remembered = outcome { withAnimation { outcome = nil } }
        }
    }
}

private struct AskItem: Identifiable { let q: String; var id: String { q } }

struct CaptureButton: View {
    let icon: String
    let label: String
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.title3)
                .frame(width: 48, height: 48)
                .background(.quaternary.opacity(0.6), in: .circle)
        }
        .accessibilityLabel(label)
        .buttonStyle(.plain)
    }
}
