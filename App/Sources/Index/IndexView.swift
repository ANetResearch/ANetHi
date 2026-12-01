import HiCore
import HiDesign
import SwiftUI

/// E4 档案公共入口（design ux-v2 §3.3 / §5.20）：便笺的「背面」。WP3 页眉只调用 `IndexView()`（sheet 里，`[.medium, .large]`）。
///
/// 规则：同一根页边线（x=54）、mono 小标 + Sans 正文、行间折线虚线；**不是**列表/卡片。
/// 修改不在 E4 里「悄悄生效」：每次改动都写回主页形成 SETTING 条（可撤销），E4 在原处留一行「已记在便笺上 · 撤销」。
/// 仅有的就地编辑是「高级」里的 Endpoint / Key / 模型名（配置值，不是开关），测试连接只回 成功/失败 + 原因。
struct IndexView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduce
    @State private var stats = IndexStats()
    @State private var query = ""
    @State private var advancedOpen = false
    @State private var written: [SettingKey: Written] = [:]
    @State private var test: (ok: Bool, text: String)?
    @State private var testing = false
    private var perms: PermissionCoordinator { .shared }
    private var faster: FasterEntries { .shared }
    @State private var hint: FasterEntry?
    @FocusState private var searchFocused: Bool

    struct Written { let eventID: String; let from: String; let to: String }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    header
                    searchRow
                    if visibleSections.isEmpty {
                        Text(LF("Nothing for \"%@\".", query)).hi(.margin).foregroundStyle(Color.sh.mutedForeground)
                            .padding(.leading, HiNote.contentX).padding(.top, 16)
                    }
                    ForEach(visibleSections, id: \.self) { section(for: $0) }
                    Spacer(minLength: 40)
                }
                .hiMarginRule()
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Color.sh.background)
            .task { await onAppear(proxy) }
            .onChange(of: phase) { _, p in if p == .active { Task { await refresh() } } }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationBackground(Color.sh.background)
        .onChange(of: model.settings.llmConfig) { _, _ in model.rebuildBrain() }
        .accessibilityElement(children: .contain)
    }

    // MARK: 头与搜索

    private var header: some View {
        HStack(alignment: .top, spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                Text(L("ARCHIVE")).hi(.stamp).foregroundStyle(Color.sh.foreground).accessibilityAddTraits(.isHeader)
                Text(L("The back of the note")).hi(.margin).foregroundStyle(Color.sh.mutedForeground)
            }
            .padding(.leading, HiNote.contentX)
            Spacer(minLength: 0)
            Button { dismiss() } label: {
                Icon(.x, size: 16).foregroundStyle(Color.sh.mutedForeground).frame(width: HiNote.minHit, height: HiNote.minHit)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L("Close"))
            .padding(.trailing, 4)
        }
        .padding(.top, 20).padding(.bottom, 6)
        .id(ArchiveSection.top)
    }

    private var searchRow: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                Icon(.search, size: 14).foregroundStyle(Color.sh.mutedForeground)
                    .frame(width: HiNote.railTrailingX - HiNote.gutter, alignment: .trailing)
                    .padding(.leading, HiNote.gutter)
                Color.clear.frame(width: HiNote.contentX - HiNote.railTrailingX, height: 1)
                TextField("", text: $query, prompt: Text(L("Find a setting")).foregroundStyle(Color.sh.mutedForeground))
                    .hi(.margin).foregroundStyle(Color.sh.foreground)
                    .focused($searchFocused)
                    .submitLabel(.search)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .frame(minHeight: HiNote.minHit)
                if !query.isEmpty {
                    Button { query = "" } label: { Icon(.x, size: 12).foregroundStyle(Color.sh.mutedForeground).frame(width: 44, height: 44) }
                        .buttonStyle(.plain).accessibilityLabel(L("Clear"))
                }
            }
            .padding(.trailing, HiNote.gutter)
            HiRuledLine()
        }
    }

    // MARK: 区段

    private var visibleSections: [ArchiveSection] {
        let all: [ArchiveSection] = [.thisPhone, .cloud, .privacy, .permissions, .faster, .agents, .display, .deleted, .about]
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return all }
        return all.filter { keywords($0).contains { $0.lowercased().contains(q) } }
    }

    /// 搜索用关键词（当前语言的区段标题 + 行标签，以及英文名，便于中英都能搜）。
    private func keywords(_ s: ArchiveSection) -> [String] {
        switch s {
        case .thisPhone: [L("THIS PHONE"), L("Memories"), L("Backup"), "memory", "backup", "storage"]
        case .cloud, .advanced: [L("CLOUD ANSWERS"), L("Cloud answers"), L("Model"), L("Advanced"), L("Own key"), "DeepSeek", "endpoint", "key", "model"]
        case .privacy: [L("PRIVACY"), L("Sent out today"), L("On-device privacy model"), L("Sensitive categories"), "privacy", "redact"]
        case .permissions: [L("PERMISSIONS"), L("Microphone"), L("Photos"), L("Camera"), L("Notifications"), L("Live Activities"), "permission"]
        case .faster: [L("FASTER WAYS IN"), L("Control Center or Lock Screen"), L("Back Tap"), L("Screenshots saved automatically"), "control center", "back tap"]
        case .agents: [L("AUTHORIZED AGENTS"), "ANet", "agent"]
        case .display: [L("DISPLAY"), L("Margin text +1"), L("On launch"), L("Return key"), "font", "keyboard", "return"]
        case .deleted: [L("Recently deleted (7 days)"), L("Restore"), "trash", "deleted"]
        case .about: [L("ABOUT"), L("Version"), L("Language"), "about", "language"]
        case .top: []
        }
    }

    @ViewBuilder private func section(for s: ArchiveSection) -> some View {
        switch s {
        case .thisPhone: thisPhone
        case .cloud: cloud
        case .privacy: privacy
        case .permissions: permissions
        case .faster: fasterEntries
        case .agents: agents
        case .display: display
        case .deleted: deleted
        case .about: about
        default: EmptyView()
        }
    }

    private var thisPhone: some View {
        IndexSection(id: .thisPhone, icon: .smartphone, title: L("THIS PHONE"), hint: L("Everything stays on this phone.")) {
            IndexRow(label: L("Memories"), value: LF("%@ · %@", stats.memories == 1 ? L("1 memory") : LF("%lld memories", stats.memories), ByteCountFormatter.string(fromByteCount: stats.bytes, countStyle: .file)))
            IndexRow(label: L("Backup"), value: L("TBD"), last: true)
        }
    }

    private var cloud: some View {
        IndexSection(id: .cloud, icon: .network, title: L("CLOUD ANSWERS"), hint: L("Redacted on this phone before anything is sent.")) {
            // 三选一收成一行菜单，首屏能看到更多区段。
            Menu {
                Picker(L("Answers from"), selection: Binding(get: { SettingsLedger.shared.current(.cloudAsk) }, set: { change(.cloudAsk, $0) })) {
                    ForEach(SettingKey.cloudAsk.values, id: \.self) { v in Text(cloudName(v)).tag(v) }
                }
            } label: {
                let cur = SettingsLedger.shared.current(.cloudAsk)
                IndexRow(label: L("Answers from"), value: cloudName(cur), sub: SettingKey.cloudAsk.afterLine(cur), trailing: {
                    Icon(.chevronDown, size: 12).foregroundStyle(Color.sh.mutedForeground)
                })
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            writtenLine(.cloudAsk)
            IndexRow(label: L("Model"), value: modelName)
            Button { withAnimation(reduce ? nil : Motion.smooth) { advancedOpen.toggle() } } label: {
                IndexRow(label: L("Advanced"), last: !advancedOpen, trailing: {
                    Icon(.chevronDown, size: 12).foregroundStyle(Color.sh.mutedForeground).rotationEffect(.degrees(advancedOpen ? 0 : -90))
                })
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(advancedOpen ? L("Expanded") : L("Collapsed"))
            .id(ArchiveSection.advanced)
            if advancedOpen { advanced.transition(reduce ? .opacity : .blurFade(blur: 1, dy: 4)) }
        }
    }

    private func cloudName(_ v: String) -> String {
        switch v { case "on": L("DeepSeek (built in)"); case "own": L("Your own key"); default: L("This phone only") }
    }

    private var modelName: String {
        switch model.settings.modelSource {
        case .builtIn: "DeepSeek v3"
        case .custom: model.settings.customFastModel.isEmpty ? L("Not set") : model.settings.customFastModel
        case .local: L("On this phone")
        }
    }

    /// 高级：自带 Endpoint / Key / 模型。就地编辑配置值；测试连接只回 成功/失败 + 原因。
    private var advanced: some View {
        @Bindable var s = model.settings
        return VStack(alignment: .leading, spacing: 4) {
            Text(L("Used when \"Your own key\" is selected.")).hi(.margin).foregroundStyle(Color.sh.mutedForeground)
            HStack(spacing: 8) {
                HiChip(L("OpenAI-compatible"), style: s.customFlavor == .openAI ? .primary : .outline) { s.customFlavor = .openAI }
                HiChip(L("Anthropic-compatible"), style: s.customFlavor == .anthropic ? .primary : .outline) { s.customFlavor = .anthropic }
            }
            .padding(.vertical, 4)
            IndexField(label: L("Endpoint"), placeholder: "https://api.openai.com/v1", text: $s.customBaseURL)
            IndexField(label: L("API key"), placeholder: "sk-…", text: $s.customAPIKey, secure: true)
            IndexField(label: L("Default model"), placeholder: "gpt-4o-mini", text: $s.customFastModel)
            IndexField(label: L("Strong model (optional)"), placeholder: "gpt-4o", text: $s.customStrongModel)
            HStack(spacing: 10) {
                HiChip(testing ? L("Testing…") : L("Test connection"), icon: .zap, disabled: testing) { Task { await runTest() } }
                if let test {
                    Text(test.text).hi(.margin).foregroundStyle(Color.sh.foreground).lineLimit(2).id(test.text)
                        .transition(reduce ? .opacity : .blurFade(blur: 1, dy: 3))
                }
            }
            .padding(.top, 6)
            Text(L("The key stays in this phone's Keychain.")).hi(.margin).foregroundStyle(Color.sh.mutedForeground).padding(.top, 2)
            IndexDash().padding(.top, 10)
        }
        .motion(value: test?.text)
    }

    private var privacy: some View {
        IndexSection(id: .privacy, icon: .shieldCheck, title: L("PRIVACY"), hint: nil) {
            IndexRow(label: L("Sent out today"), value: stats.sentToday == 0 ? L("Nothing") : LF("%lld times, redacted", stats.sentToday))
            IndexRow(label: L("On-device privacy model"), value: privacyStateText)
            IndexRow(label: L("Send sensitive categories"), sub: SettingKey.sensitive.afterLine(SettingsLedger.shared.current(.sensitive)), last: true, trailing: {
                Toggle("", isOn: Binding(get: { SettingsLedger.shared.current(.sensitive) == "on" },
                                         set: { change(.sensitive, $0 ? "on" : "off") }))
                    .labelsHidden().toggleStyle(.sh)
                    .accessibilityLabel(L("Send sensitive categories"))
            })
            writtenLine(.sensitive)
        }
    }

    private var privacyStateText: String {
        switch model.privacyState {
        case .ready: model.privacy.backend == .neuralEngine ? L("Ready · Neural Engine") : L("Ready · GPU")
        case .warming: L("Preparing")
        case .idle: L("Not loaded")
        case .missing: L("Not installed · rules only")
        case .failed: L("Load failed · rules only")
        }
    }

    private var permissions: some View {
        IndexSection(id: .permissions, icon: .lock, title: L("PERMISSIONS"), hint: L("Asked only when you first need them.")) {
            permRow(.mic)
            permRow(.photos)
            permRow(.camera)
            permRow(.notifications)
            let live = perms.liveActivitiesOn
            IndexRow(label: L("Live Activities"), value: live ? L("On") : L("Off"), trailing: {
                if !live { HiChip(L("Open Settings"), style: .outline) { perms.openSettings() } }
            })
            IndexRow(label: HiPermission.screen.name, value: L("Asked each time"), last: true)
        }
    }

    private func permRow(_ p: HiPermission) -> some View {
        let st = perms.states[p] ?? .notDetermined
        return IndexRow(label: p.name, value: permText(st), trailing: {
            if st == .denied { HiChip(L("Open Settings"), style: .outline) { perms.openSettings() } }
            else if st == .limited { HiChip(L("Manage"), style: .outline) { perms.manageLimitedPhotos() } }
        })
    }

    private func permText(_ s: PermState) -> String {
        switch s {
        case .granted: L("On")
        case .limited: L("Selected photos only")
        case .denied: L("Off")
        case .notDetermined: L("Not asked yet")
        }
    }

    private var fasterEntries: some View {
        IndexSection(id: .faster, icon: .zap, title: L("FASTER WAYS IN"), hint: nil) {
            ForEach(Array(FasterEntry.allCases.enumerated()), id: \.element) { i, e in
                let last = i == FasterEntry.allCases.count - 1
                VStack(alignment: .leading, spacing: 0) {
                    IndexRow(label: e.title, last: last && hint != e, trailing: { fasterTrailing(e) })
                    if hint == e || (e == .backTap && !faster.ready.contains(e)) {
                        Text(e.hint).hi(.margin).foregroundStyle(Color.sh.mutedForeground).padding(.bottom, 10)
                        if !last { IndexDash() }
                    }
                }
            }
        }
    }

    @ViewBuilder private func fasterTrailing(_ e: FasterEntry) -> some View {
        if e == .backTap {
            HiChip(faster.ready.contains(e) ? L("Ready") : L("I set it up"), style: faster.ready.contains(e) ? .plain : .outline) {
                faster.toggleManual(e, model: model)
            }
        } else if faster.ready.contains(e) {
            Text(L("Ready")).hi(.margin).foregroundStyle(Color.sh.mutedForeground)
        } else {
            HiChip(L("Add"), style: .outline) {
                if e == .screenshots { faster.enableScreenshots(model: model); dismiss() }
                else { withAnimation(reduce ? nil : Motion.smooth) { hint = hint == e ? nil : e } }
            }
        }
    }

    private var agents: some View {
        IndexSection(id: .agents, icon: .bot, title: L("AUTHORIZED AGENTS"), hint: nil) {
            IndexRow(label: L("Agents"), value: L("None yet"))
            IndexRow(label: "ANet", value: L("Not connected"), last: true, trailing: {
                HiChip(L("Pair · coming soon"), style: .outline, disabled: true) {}
            })
        }
    }

    private var display: some View {
        IndexSection(id: .display, icon: .sliders, title: L("DISPLAY"), hint: nil) {
            IndexRow(label: SettingKey.marginPlus.title, sub: SettingKey.marginPlus.afterLine(SettingsLedger.shared.current(.marginPlus)), trailing: {
                Toggle("", isOn: Binding(get: { SettingsLedger.shared.current(.marginPlus) == "on" },
                                         set: { change(.marginPlus, $0 ? "on" : "off") }))
                    .labelsHidden().toggleStyle(.sh).accessibilityLabel(SettingKey.marginPlus.title)
            })
            choiceRow(.launch)
            choiceRow(.enterKey, last: true)
            writtenLine(.marginPlus)
            writtenLine(.launch)
            writtenLine(.enterKey)
        }
    }

    private func choiceRow(_ key: SettingKey, last: Bool = false) -> some View {
        IndexRow(label: key.title, sub: key.afterLine(SettingsLedger.shared.current(key)), last: last, trailing: {
            HStack(spacing: 6) {
                ForEach(key.values, id: \.self) { v in
                    HiChip(key.valueName(v), style: SettingsLedger.shared.current(key) == v ? .primary : .outline) { change(key, v) }
                }
            }
        })
    }

    private var deleted: some View {
        IndexSection(id: .deleted, icon: .trash, title: L("Recently deleted (7 days)").uppercased(with: Locale.current), hint: nil) {
            if stats.trash.isEmpty {
                IndexRow(label: L("Nothing deleted."), last: true).foregroundStyle(Color.sh.mutedForeground)
            } else {
                ForEach(Array(stats.trash.enumerated()), id: \.element.id) { i, item in
                    IndexRow(label: trashTitle(item), sub: item.deletedAt.map { L("Deleted") + " " + $0.formatted(.relative(presentation: .named)) },
                             last: i == stats.trash.count - 1, trailing: {
                        HStack(spacing: 4) {
                            HiChip(L("Restore"), icon: .refreshCw, style: .outline) { stats.restore(item, model: model); HiHaptics.impactLight() }
                            Menu {
                                Button(L("Delete now"), role: .destructive) { stats.deleteForever(item, model: model) }
                            } label: {
                                Icon(.ellipsis, size: 14).foregroundStyle(Color.sh.mutedForeground).frame(width: 36, height: 36).contentShape(Rectangle())
                            }
                            .accessibilityLabel(L("More"))
                        }
                    })
                }
            }
        }
    }

    private func trashTitle(_ m: MemoryItem) -> String {
        let t = m.title ?? m.userText ?? m.contentText ?? ""
        let one = t.replacingOccurrences(of: "\n", with: " ")
        return one.isEmpty ? L("Untitled") : String(one.prefix(60))
    }

    private var about: some View {
        IndexSection(id: .about, icon: .info, title: L("ABOUT"), hint: nil) {
            HStack(spacing: 12) {
                Image("AnetSmile").resizable().scaledToFit().frame(width: 32, height: 32).accessibilityLabel("ANet")
                VStack(alignment: .leading, spacing: 2) {
                    Text(LF("ANet Hi %@", Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")).hi(.note).foregroundStyle(Color.sh.foreground)
                    Image("AgentNetworkWordmark").resizable().renderingMode(.template).scaledToFit().frame(height: 11)
                        .foregroundStyle(Color.sh.mutedForeground).accessibilityLabel("Agent Network")
                }
            }
            .padding(.vertical, 10)
            IndexDash()
            IndexRow(label: L("Language"), value: L("Follows the system · English or 简体中文"), last: true)
        }
    }

    // MARK: 写回

    private func change(_ key: SettingKey, _ value: String) {
        let from = SettingsLedger.shared.current(key)
        guard let id = SettingsLedger.shared.change(key, to: value) else { return }
        HiHaptics.selection()
        withAnimation(reduce ? nil : Motion.smooth) { written[key] = Written(eventID: id, from: from, to: value) }
    }

    @ViewBuilder private func writtenLine(_ key: SettingKey) -> some View {
        if let w = written[key] {
            HStack(spacing: 8) {
                Text(L("Written on the note")).hi(.margin).foregroundStyle(Color.sh.mutedForeground)
                HiChip(L("Undo"), style: .outline) {
                    SettingsLedger.shared.undo(eventID: w.eventID, key: key.rawValue, from: w.from, to: w.to)
                    withAnimation(reduce ? nil : Motion.smooth) { written[key] = nil }
                }
                Spacer(minLength: 0)
            }
            .padding(.bottom, 6)
            .transition(reduce ? .opacity : .blurFade(blur: 1, dy: 3))
        }
    }

    // MARK: 测试 / 加载

    private func runTest() async {
        testing = true; test = nil
        defer { testing = false }
        test = await ConnectionTest.run(model.settings.llmConfig)
        if test?.ok == true { HiHaptics.success() } else { HiHaptics.error() }
    }

    private func refresh() async {
        stats.load(model: model)
        await perms.refresh()
        await faster.refresh(model: model)
    }

    private func onAppear(_ proxy: ScrollViewProxy) async {
        stats.load(model: model)
        var target = HiRoutes.pendingSection
        HiRoutes.pendingSection = nil
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        if let i = args.firstIndex(of: "-HiIndexScroll"), i + 1 < args.count { target = ArchiveSection(rawValue: args[i + 1]) }
        if args.contains("-HiIndexAdvanced") { advancedOpen = true; target = .advanced }
        #endif
        if target == .advanced { advancedOpen = true }
        await perms.refresh()
        await faster.refresh(model: model)
        if let target, target != .top {
            try? await Task.sleep(for: .milliseconds(150))
            withAnimation(reduce ? nil : Motion.smoothOut(Motion.medium)) { proxy.scrollTo(target, anchor: .top) }
        }
    }
}
