import HiCore
import HiDesign
import SwiftUI

/// 设置页（§6.7，齿轮是唯一入口）：句子式行，56 pt，`you` 22 pt 标签，右侧 `mutedForeground` 的值；没有 iOS 开关，没有胶囊。
/// 每个会循环的行（Language / Speech / Live captions / Cloud answers / Smart fix / Quiet greeting）点一下换值，并写一条 SETTING 条。
/// Model / Privacy / Permissions / Faster entries / Recently deleted / About 是页内替换的二级页（右滑只退一级）。
struct SettingsPage: View {
    struct Written: Equatable { var key: SettingKey; var eventID: String; var from: String; var to: String }

    let session: NoteSession
    @State private var written: Written?

    var body: some View {
        let _ = LanguageModel.shared.current
        VStack(alignment: .leading, spacing: 0) {
            ForEach([SettingKey.language, .speech, .liveCaptions, .cloudAsk, .smartFix, .quietGreeting], id: \.self) { k in
                CycleRow(session: session, key: k, written: $written)
            }
            link(.model, "set.model", value: modelName)
            link(.privacy, "set.privacy")
            link(.permissions, "set.perm")
            link(.faster, "set.faster")
            link(.deleted, "set.deleted")
            SentenceRow(V3.strip("set.backup"), value: V3.strip("set.backup.none"), style: .setting)
            link(.about, "set.about")
        }
        .onAppear { SettingsLedger.shared.model = session.model }
    }

    private func link(_ sub: ShellState.SettingsSub, _ key: String, value: String? = nil) -> some View {
        SentenceRow(V3.strip(key), value: value, style: .setting) {
            withAnimation(Motion.smoothOut(Motion.fast)) { session.shell.settingsSub = sub }
        }
    }

    private var modelName: String {
        switch session.model.settings.modelSource {
        case .builtIn: "DeepSeek"
        case .custom: session.model.settings.customFastModel.isEmpty ? V3.strip("set.model.own") : session.model.settings.customFastModel
        case .local: V3.strip("set.model.phone")
        }
    }

    static func title(for sub: ShellState.SettingsSub) -> String {
        switch sub {
        case .model: V3.strip("set.model")
        case .privacy: V3.strip("set.privacy")
        case .permissions: V3.strip("set.perm")
        case .faster: V3.strip("set.faster")
        case .deleted: V3.strip("set.deleted")
        case .about: V3.strip("set.about")
        }
    }
}

/// 设置的二级页内容。
struct SettingsSubPage: View {
    let session: NoteSession
    let sub: ShellState.SettingsSub
    @State private var written: SettingsPage.Written?

    var body: some View {
        let _ = LanguageModel.shared.current
        switch sub {
        case .model: ModelSettings(session: session, written: $written)
        case .privacy: PrivacySettings(session: session, written: $written)
        case .permissions: PermissionSettings()
        case .faster: FasterSettings(session: session)
        case .deleted: DeletedSettings(session: session)
        case .about: AboutSettings()
        }
    }
}

// MARK: Model

private struct ModelSettings: View {
    let session: NoteSession
    @Binding var written: SettingsPage.Written?
    @State private var test: (ok: Bool, text: String)?
    @State private var testing = false

    var body: some View {
        @Bindable var s = session.model.settings
        VStack(alignment: .leading, spacing: 0) {
            CycleRow(session: session, key: .cloudAsk, written: $written)
            SentenceRow(V3.strip("set.model"), value: model, style: .setting)
            if s.modelSource == .custom {
                field(V3.strip("set.model.own"), "https://api.openai.com/v1", $s.customBaseURL, secure: false)
                field("API key", "sk-…", $s.customAPIKey, secure: true)
                field(V3.strip("set.model"), "gpt-4o-mini", $s.customFastModel, secure: false)
                VStack(alignment: .leading, spacing: 8) {
                    TextAction(testing ? V3.thread("task.sending") : V3.strip("set.model.test")) { Task { await run() } }
                    if let test { Text(verbatim: test.text).conversationText(.caption).fixedSize(horizontal: false, vertical: true) }
                }
                .padding(.top, 12)
            }
        }
        .onChange(of: s.llmConfig) { _, _ in session.model.rebuildBrain() }
    }

    private var model: String {
        switch session.model.settings.modelSource {
        case .builtIn: "DeepSeek"
        case .custom: session.model.settings.customFastModel.isEmpty ? V3.strip("set.model.own") : session.model.settings.customFastModel
        case .local: V3.strip("set.model.phone")
        }
    }

    private func field(_ title: String, _ prompt: String, _ text: Binding<String>, secure: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: title).conversationText(.caption).padding(.top, 12)
            Group {
                if secure { SecureField("", text: text, prompt: Text(verbatim: prompt).foregroundStyle(Color.sh.mutedForeground)) }
                else { TextField("", text: text, prompt: Text(verbatim: prompt).foregroundStyle(Color.sh.mutedForeground)) }
            }
            .conversationFont(.you).foregroundStyle(Color.sh.foreground)
            .textInputAutocapitalization(.never).autocorrectionDisabled()
            .frame(minHeight: 44)
            HairlineRule()
        }
    }

    private func run() async {
        guard !testing else { return }
        testing = true; test = nil
        test = await ConnectionTest.run(session.model.settings.llmConfig)
        testing = false
    }
}

// MARK: Privacy

private struct PrivacySettings: View {
    let session: NoteSession
    @Binding var written: SettingsPage.Written?
    @State private var stats = IndexStats()

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SentenceRow(V3.strip("set.privacy.today"),
                        value: stats.sentToday == 0 ? V3.strip("set.privacy.none") : V3.format("set.privacy.times", .strip, stats.sentToday), style: .setting)
            SentenceRow(L("On-device privacy model"), value: privacyState, style: .setting)
            CycleRow(session: session, key: .sensitive, written: $written)
        }
        .task { stats.load(model: session.model) }
    }

    private var privacyState: String {
        let m = session.model
        switch m.privacyState {
        case .ready: return m.privacy.backend == .neuralEngine ? L("Ready · Neural Engine") : L("Ready · GPU")
        case .warming: return L("Preparing")
        case .idle: return L("Not loaded")
        case .missing: return L("Not installed · rules only")
        case .failed: return L("Load failed · rules only")
        }
    }
}

// MARK: Permissions

private struct PermissionSettings: View {
    private var perms: PermissionCoordinator { .shared }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach([HiPermission.mic, .photos, .camera, .notifications], id: \.self) { p in
                let st = perms.states[p] ?? .notDetermined
                SentenceRow(p.name, value: text(st), style: .setting) { act(st) }
            }
            SentenceRow(V3.strip("set.perm.live"), value: perms.liveActivitiesOn ? V3.strip("perm.on") : V3.strip("perm.off"), style: .setting)
            TextAction(V3.strip("set.perm.open")) { perms.openSettings() }.padding(.top, 16)
        }
        .task { await perms.refresh() }
    }

    private func text(_ s: PermState) -> String {
        switch s {
        case .granted: V3.strip("perm.on")
        case .limited: V3.strip("perm.limited")
        case .denied: V3.strip("perm.off")
        case .notDetermined: V3.strip("perm.ask")
        }
    }

    private func act(_ s: PermState) {
        if s == .denied { perms.openSettings() } else if s == .limited { perms.manageLimitedPhotos() }
    }
}

// MARK: Faster entries

private struct FasterSettings: View {
    let session: NoteSession
    private var faster: FasterEntries { .shared }
    @State private var hint: FasterEntry?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(FasterEntry.allCases) { e in
                VStack(alignment: .leading, spacing: 0) {
                    SentenceRow(e.title, value: faster.ready.contains(e) ? V3.strip("faster.ready") : V3.strip("faster.add"), style: .setting, rule: hint != e) { tap(e) }
                    if hint == e {
                        Text(verbatim: e.hint).conversationText(.caption).fixedSize(horizontal: false, vertical: true).padding(.bottom, 12)
                        HairlineRule()
                    }
                }
            }
        }
        .task { await faster.refresh(model: session.model) }
    }

    private func tap(_ e: FasterEntry) {
        if e == .backTap { faster.toggleManual(e, model: session.model) }
        else if faster.ready.contains(e) { return }
        else if e == .screenshots { faster.enableScreenshots(model: session.model) }
        else { withAnimation(Motion.smoothOut(Motion.fast)) { hint = hint == e ? nil : e } }
    }
}

// MARK: Recently deleted

private struct DeletedSettings: View {
    let session: NoteSession
    @State private var stats = IndexStats()

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if stats.trash.isEmpty {
                Text(verbatim: V3.strip("set.deleted.none")).conversationText(.hi, ink: ConversationTokens.Ink.secondaryAction)
            }
            ForEach(stats.trash) { item in
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: title(item)).conversationText(.hi).lineLimit(2)
                    if let at = item.deletedAt { Text(verbatim: StripFormat.relative(at, now: session.now)).conversationText(.caption) }
                    HStack(spacing: 20) {
                        TextAction(V3.strip("set.deleted.restore")) { stats.restore(item, model: session.model); session.refreshToday() }
                        TextAction(V3.strip("set.deleted.now"), secondary: true) { stats.deleteForever(item, model: session.model) }
                    }
                }
                .padding(.vertical, 14)
                HairlineRule()
            }
        }
        .task { stats.load(model: session.model) }
    }

    private func title(_ m: MemoryItem) -> String {
        let t = (m.title ?? m.userText ?? m.contentText ?? "").replacingOccurrences(of: "\n", with: " ")
        return t.isEmpty ? "—" : String(t.prefix(60))
    }
}

// MARK: About

private struct AboutSettings: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(verbatim: V3.format("set.about.version", .strip, Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")).conversationText(.hi)
            Image("AgentNetworkWordmark").resizable().renderingMode(.template).scaledToFit().frame(height: 12)
                .foregroundStyle(Color.sh.mutedForeground).frame(maxWidth: .infinity, alignment: .leading).accessibilityLabel(Text(verbatim: "Agent Network"))   // 品牌名，刻意不翻译
            Text(verbatim: V3.strip("set.about.note")).conversationText(.caption).fixedSize(horizontal: false, vertical: true)
        }
    }
}
