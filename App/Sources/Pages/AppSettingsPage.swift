import HiCore
import HiDesign
import SwiftUI
import UIKit

/// Settings 页（规格 8.3）。v3 `SettingsPage` / `LanguageSurfaces` 的每一行都在这里：**没有任何设置被丢掉**。
///
/// | v3 行 | v4 位置 |
/// |---|---|
/// | Language / Speech language / Quiet greeting | General |
/// | Live captions / Smart fix / Faster entries（Control Center、Screenshots、Back Tap） | Capture |
/// | Cloud answers / Model（own key + 测试连接）/ Sensitive categories / On-device model / Sent today / Permissions | Privacy |
/// | Pair now（Tasks / Agents 的入口）| Network |
/// | Recently deleted / Backup / 空间占用 | Storage |
/// | About / 版本 / 许可 | About |
///
/// 每次改动仍写一条 `SettingsLedger` 事件（可撤销的审计），界面只给一个 Toast `Saved · Undo`。
struct AppSettingsPage: View {
    let session: NoteSession
    @State private var rev = 0
    @State private var stats = IndexStats()
    @State private var storage = PageStorageModel()
    @State private var test: (ok: Bool, text: String)?
    @State private var testing = false
    @State private var deletedOpen = false
    @State private var purging: MemoryItem?
    @State private var node = NodeModel.shared
    // Watercolor cards (doc 31 3.6): the key drawer and "Remove all cards".
    @State private var keyDrawer = false
    /// The Ask Hi control has started listening on this phone (`ListenCapture.controlRanKey`); updates while Settings is open.
    @AppStorage(ListenCapture.controlRanKey) private var askHiControlRan = false
    @State private var keyDraft = ""
    @State private var keyFieldID = UUID()
    @State private var keyPasteCount: Int?
    @State private var removingCards = false
    @Environment(\.dynamicTypeSize) private var dts

    private var perms: PermissionCoordinator { .shared }
    private var faster: FasterEntries { .shared }
    private var ledger: SettingsLedger { .shared }

    var body: some View {
        let _ = LanguageModel.shared.current
        let _ = rev
        PageScaffold(session: session, title: V4.menu("settings")) {
            ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 32) {
                    general
                    capture
                    privacy
                    agents.id("settings-agents")
                    network.id("settings-network")
                    if node.isAvailable || InboxWiring.center?.isPaired == true { InboxSettingsGroup(session: session).id("settings-inbox") }
                    if !LocalComputers.shared.rows.isEmpty { LocalComputersGroup(session: session).id("settings-computers") }
                    storageGroup
                    about
                    #if DEBUG
                    developer
                    #endif
                }
                .padding(.horizontal, HomeMetrics.contentInset).padding(.top, 8).padding(.bottom, 56)
            }
            .scrollIndicators(.hidden)
            #if DEBUG
            .task {
                // `-HiScrollTo settings-cards` (with `-HiScene page-settings`): the Paint cards rows; `-HiCardKeyDrawer` opens the key drawer.
                let args = ProcessInfo.processInfo.arguments
                if let i = args.firstIndex(of: "-HiScrollTo"), i + 1 < args.count {
                    try? await Task.sleep(for: .milliseconds(500))
                    proxy.scrollTo(args[i + 1], anchor: .top)
                    if args.contains("-HiCardKeyDrawer") { keyDrawer = true }
                    return
                }
                guard let scene = DebugScenes.launch.scene, scene.hasPrefix("settings-network") || scene == "settings-agents" else { return }
                try? await Task.sleep(for: .milliseconds(500))
                proxy.scrollTo(scene == "settings-agents" ? "settings-agents" : "settings-network", anchor: .top)
            }
            #endif
            }
        }
        .task {
            ledger.model = session.model
            await LocalComputers.shared.reload()
            stats.load(model: session.model)
            await perms.refresh()
            await faster.refresh(model: session.model)
            await storage.load(session)
        }
        .shAlertDialog(
            isPresented: Binding(get: { purging != nil }, set: { if !$0 { purging = nil } }),
            title: V4.pages("forget.now.q"), description: V4.pages("forget.now.d"), cancel: V4.pages("common.cancel"),
            action: ShAlertAction(V4.pages("set.deleted.now"), role: .destructive) {
                if let m = purging { stats.deleteForever(m, model: session.model) }
                purging = nil
            })
        .shAlertDialog(
            isPresented: $removingCards,
            title: V4.pages("set.cards.removeAll.q"), description: V4.pages("set.cards.removeAll.d"), cancel: V4.pages("common.cancel"),
            action: ShAlertAction(V4.pages("set.cards.removeAll.ok"), role: .destructive) {
                CardWiring.live?.removeAll()
                HiHaptics.success()
                Task { await storage.load(session) }
            })
        .shDrawer(isPresented: $keyDrawer, detents: .medium) { keyDrawerContent }
        // Closed any way (Save, swipe, tap outside): nothing pasted stays in the field, its undo buffer or the pasteboard.
        .onChange(of: keyDrawer) { _, open in if !open { clearKeyDraft() } }
    }

    // MARK: 账本：写 SETTING 事件 + Toast `Saved · Undo`

    private func value(_ k: SettingKey) -> String { _ = rev; return ledger.current(k) }

    private func set(_ k: SettingKey, to v: String, toast: Bool = true) {
        ledger.model = session.model
        let from = ledger.current(k)
        guard from != v, let id = ledger.change(k, to: v, in: session.store) else { return }
        rev += 1
        session.refreshToday()
        guard toast else { return }
        session.model.toaster.show(V4.pages("toast.saved"), action: (V4.pages("common.undo"), {
            ledger.undo(eventID: id, key: k.rawValue, from: from, to: v, in: session.store)
            rev += 1
        }))
    }

    private func flag(_ k: SettingKey, on: String = "on", off: String = "off") -> Binding<Bool> {
        Binding(get: { value(k) == on }, set: { set(k, to: $0 ? on : off) })
    }

    // MARK: Agents（文档 17 §12.1：锁屏上允许一次 / 锁屏显示任务 / 委派）。和其余设置一样走账本：SETTING 条 + Toast `Saved · Undo`。

    private var agents: some View {
        SettingsGroup(V4.pages("settings.agents")) {
            SettingsSwitch(label: V4.pages("settings.agents.allowonce"), description: V4.pages("settings.agents.allowonce.d"), isOn: flag(.agentAllowOnce))
            ShSeparator()
            SettingsSwitch(label: V4.pages("settings.agents.showtask"), description: V4.pages("settings.agents.showtask.d"), isOn: flag(.agentShowTask))
            ShSeparator()
            VStack(alignment: .leading, spacing: 8) {
                ShFieldLabel(V4.pages("settings.agents.delegation"))
                ShToggleGroup(selection: Binding(get: { value(.agentDelegation) }, set: { set(.agentDelegation, to: $0) }),
                              items: [("never", V4.pages("settings.agents.delegation.never"), nil),
                                      ("ask", V4.pages("settings.agents.delegation.ask"), nil)],
                              variant: .outline, size: .sm)
                Text(V4.pages("settings.agents.delegation.d")).hiType(.caption).foregroundStyle(Color.sh.mutedForeground).fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 8)
        }
    }

    // MARK: General

    private var general: some View {
        SettingsGroup(V4.pages("settings.general")) {
            languageRow
            ShSeparator()
            speechRow
            ShSeparator()
            SettingsSwitch(label: V4.pages("settings.greeting"), description: nil, isOn: flag(.quietGreeting, on: "off", off: "on"))
        }
    }

    @ViewBuilder private var languageRow: some View {
        let picker = ShToggleGroup(selection: Binding(get: { LanguageModel.shared.current }, set: { session.setLanguage($0) }),
                                   items: [(AppLanguage.en, V4.menu("lang.en"), nil), (AppLanguage.zhHans, V4.menu("lang.zh"), nil)],
                                   variant: .outline, size: .sm)
        if dts >= .accessibility2 {
            // Like the speech row: at the largest sizes the label and the control stack, so neither truncates nor goes vertical.
            VStack(alignment: .leading, spacing: 8) { ShFieldLabel(V4.pages("settings.language")); picker }
                .padding(.vertical, 8)
        } else {
            SettingsRow(V4.pages("settings.language")) {
                picker.frame(width: HiFont.scaled(132, .callout, at: dts))      // grows with its labels
            }
        }
    }

    @ViewBuilder private var speechRow: some View {
        let sel = Binding<String>(get: { value(.speech) }, set: { set(.speech, to: $0) })
        let items: [(String, String, LucideIcon?)] = [("auto", V4.pages("settings.speech.auto"), nil), ("zh", V4.pages("speech.zh"), nil), ("en", V4.pages("speech.en"), nil)]
        if dts >= .accessibility2 {
            VStack(alignment: .leading, spacing: 8) { ShFieldLabel(V4.pages("settings.speech")); ShToggleGroup(selection: sel, items: items, variant: .outline, size: .sm) }
                .padding(.vertical, 8)
        } else {
            // 窄屏（375 pt）一行放不下标签 + 三段控件：标签不许竖排，放不下就改成上下两行。
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    ShFieldLabel(V4.pages("settings.speech")).lineLimit(1).fixedSize(horizontal: true, vertical: false)
                    Spacer(minLength: 0)
                    ShToggleGroup(selection: sel, items: items, variant: .outline, size: .sm).frame(width: 232)
                }
                .padding(.vertical, 4)
                VStack(alignment: .leading, spacing: 8) { ShFieldLabel(V4.pages("settings.speech")); ShToggleGroup(selection: sel, items: items, variant: .outline, size: .sm) }
                    .padding(.vertical, 8)
            }
        }
    }

    // MARK: Capture

    private var capture: some View {
        SettingsGroup(V4.pages("settings.capture")) {
            SettingsSwitch(label: V4.pages("set.live"), description: V4.pages("set.live.d"), isOn: flag(.liveCaptions))
            ShSeparator()
            SettingsSwitch(label: V4.pages("set.smart"), description: V4.pages("set.smart.d"), isOn: flag(.smartFix))
            if DeviceTraits.hasActionButton {
                ShSeparator()
                actionButtonRow
            }
            ForEach(FasterEntry.allCases) { e in
                ShSeparator()
                fasterRow(e)
            }
        }
    }

    /// Round 5 (doc 20 section 3): one step to put "Ask Hi" on the Action Button, and "press it now to test". The value turns to
    /// "Control reached Hi" only after the Ask Hi control itself started listening on this phone (not Siri, Back Tap or a link),
    /// and it updates live: press the button with Settings open and Hi comes to the front listening (round 5 review).
    private var actionButtonRow: some View {
        SettingsRow(V4.pages("set.action"), description: V4.pages("set.action.d")) {
            SettingsValue(askHiControlRan ? V4.pages("set.action.ok") : V4.pages("set.action.untried"))
        }
        .accessibilityIdentifier("settings.actionButton")
    }

    @ViewBuilder private func fasterRow(_ e: FasterEntry) -> some View {
        let ready = faster.ready.contains(e)
        switch e {
        case .screenshots:
            SettingsSwitch(label: e.title, description: e.hint, isOn: Binding(get: { ready }, set: { if $0 { faster.enableScreenshots(model: session.model) } }))
        case .backTap:
            SettingsSwitch(label: e.title, description: e.hint, isOn: Binding(get: { ready }, set: { _ in faster.toggleManual(e, model: session.model) }))
        case .controls:
            SettingsRow(e.title, description: ready ? nil : e.hint) { SettingsValue(ready ? V4.pages("faster.ready") : V4.pages("faster.add")) }
        }
    }

    // MARK: Privacy

    private var privacy: some View {
        let cloud = value(.cloudAsk)
        return SettingsGroup(V4.pages("settings.privacy")) {
            SettingsSwitch(label: V4.pages("settings.deepseek"), description: V4.pages("settings.deepseek.d"),
                           isOn: Binding(get: { value(.cloudAsk) != "off" }, set: { set(.cloudAsk, to: $0 ? "on" : "off") }))
            if cloud != "off" {
                ShSeparator()
                SettingsRow(V4.pages("set.model")) {
                    ShToggleGroup(selection: Binding(get: { value(.cloudAsk) }, set: { set(.cloudAsk, to: $0) }),
                                  items: [("on", "DeepSeek", nil), ("own", V4.pages("set.model.own.short"), nil)], variant: .outline, size: .sm)
                    .frame(width: 196)
                }
            }
            if cloud == "own" { ownModel }
            ShSeparator()
            SettingsSwitch(label: V4.pages("set.sensitive"), description: V4.pages("set.sensitive.d"), isOn: flag(.sensitive))
            ShSeparator()
            paintCards.id("settings-cards")
            ShSeparator()
            SettingsRow(V4.pages("set.ondevice")) { SettingsValue(privacyState) }
            ShSeparator()
            SettingsRow(V4.pages("set.sentToday")) {
                SettingsValue(stats.sentToday == 0 ? V4.pages("set.sentToday.none") : V4.pages("set.sentToday.n", stats.sentToday))
            }
            ShSeparator()
            // 意图规格 8.5：纠正日志只在这部手机上；这里一键清掉并让偏置归零。
            SettingsRow(V4.pages("set.resetintent"), description: V4.pages("set.resetintent.d")) {
                ShButton(V4.pages("set.resetintent.btn"), variant: .outline, size: .sm) {
                    session.router.resetLearning()
                    HiHaptics.success()
                    session.model.toaster.show(V4.pages("set.resetintent.done"))
                }
                .accessibilityIdentifier("settings.resetintent")
            }
            ShSeparator()
            permissions
        }
    }

    @ViewBuilder private var ownModel: some View {
        @Bindable var s = session.model.settings
        VStack(alignment: .leading, spacing: 12) {
            ShField(V4.pages("set.model.url")) { ShInput("https://api.openai.com/v1", text: $s.customBaseURL) }
            ShField(V4.pages("set.model.key")) { ShInput("sk-…", text: $s.customAPIKey, secure: true) }
            ShField(V4.pages("set.model.name")) { ShInput("gpt-4o-mini", text: $s.customFastModel) }
            HStack(spacing: 12) {
                ShButton(V4.pages("set.model.test"), variant: .outline, size: .sm, loading: testing) { Task { await runTest() } }
                if let test { Text(test.text).hiType(.caption, script: .of(test.text)).foregroundStyle(Color.sh.mutedForeground) }
            }
        }
        .padding(.vertical, 12)
        .onChange(of: s.llmConfig) { _, _ in session.model.rebuildBrain() }
    }

    // MARK: Paint cards (doc 31 3.6). The key's value is never displayed, pre-filled or logged.

    @ViewBuilder private var paintCards: some View {
        let _ = rev
        SettingsSwitch(label: V4.pages("set.paint"), description: paintLine, isOn: flag(.paintCards))
            .accessibilityIdentifier("settings.paintCards")
        ShSeparator()
        // The status is the row's description (never any part of the key); the actions sit where a row's control sits.
        SettingsRow(V4.pages("set.paint.key"), description: keyStatusText) {
            VStack(alignment: .trailing, spacing: 8) {
                ShButton(V4.pages("set.paint.key.replace"), variant: .outline, size: .sm) { keyDraft = ""; keyFieldID = UUID(); keyPasteCount = nil; keyDrawer = true }
                    .accessibilityIdentifier("settings.imageKey.replace")
                if CardKey.shared.source == "own" {
                    ShButton(V4.pages("set.paint.key.reset"), variant: .outline, size: .sm) {
                        // No Undo: the own key is deleted, there is nothing to go back to. The ledger records the source only.
                        set(.imageKey, to: "builtIn", toast: false)
                        CardWiring.live?.reload()
                        session.model.toaster.show(V4.pages("toast.saved"))
                    }
                    .accessibilityIdentifier("settings.imageKey.reset")
                }
            }
        }
        // No identifier on the row itself: a container's identifier would replace its buttons' own (CardKeyDrawerUITests finds them).
    }

    /// The statement, or (when cards cannot work) the reason. The switch keeps its own value.
    private var paintLine: String {
        guard value(.paintCards) == "on", let a = CardWiring.live?.computeAvailability() else { return V4.pages("set.paint.d") }
        switch a {
        case .needsCloud: return V4.pages("set.paint.needsCloud")
        case .noKey: return V4.pages("set.paint.nokey")
        case .keyRejected: return V4.pages("set.paint.rejected")
        default: return V4.pages("set.paint.d")
        }
    }

    private var keyStatusText: String {
        switch CardKey.shared.status {
        case .builtIn: V4.pages("set.paint.key.builtin")
        case .own: V4.pages("set.paint.key.own")
        case .none: V4.pages("set.paint.key.none")
        case .rejected: V4.pages("set.paint.rejected")
        }
    }

    private var keyDrawerContent: some View {
        VStack(alignment: .leading, spacing: 0) {
            ShDrawerHeader {
                ShDrawerTitle(V4.pages("set.paint.key.title"))
                ShDrawerDescription(V4.pages("set.paint.key.d"))
            }
            ShField(V4.pages("set.paint.key")) {
                ShInput(V4.pages("set.paint.key.placeholder"), text: $keyDraft, secure: true)
                    .id(keyFieldID)
                    .accessibilityIdentifier("settings.imageKey.field")
            }
            .padding(.horizontal, 16)
            .onChange(of: keyDraft) { old, new in
                // A paste arrives as many characters at once: remember the pasteboard's change count (its content is never read).
                if new.count - old.count > 1 { keyPasteCount = UIPasteboard.general.changeCount }
            }
            ShDrawerFooter {
                ShButton(V4.pages("set.paint.key.save")) { saveKey() }
                    .disabled(keyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .accessibilityIdentifier("settings.imageKey.save")
            }
        }
    }

    /// Clears the field and drops its undo buffer (a new field); clears the pasteboard only if it still holds what was pasted.
    private func clearKeyDraft() {
        keyDraft = ""
        keyFieldID = UUID()
        if let c = keyPasteCount, UIPasteboard.general.changeCount == c { UIPasteboard.general.items = [] }
        keyPasteCount = nil
    }

    private func saveKey() {
        let from = CardKey.shared.source
        CardKey.shared.replace(with: keyDraft)
        clearKeyDraft()
        keyDrawer = false
        ledger.model = session.model
        ledger.recordImageKeyReplaced(from: from, in: session.store)
        session.refreshToday()
        CardWiring.live?.reload()
        rev += 1
        HiHaptics.success()
        session.model.toaster.show(V4.pages("set.paint.key.saved"))
    }

    private func runTest() async {
        guard !testing else { return }
        testing = true; test = nil
        test = await ConnectionTest.run(session.model.settings.llmConfig)
        testing = false
    }

    private var privacyState: String {
        let m = session.model
        switch m.privacyState {
        case .ready: return m.privacy.backend == .neuralEngine ? V4.pages("priv.ready.ne") : V4.pages("priv.ready.gpu")
        case .warming: return V4.pages("priv.warming")
        case .idle: return V4.pages("priv.idle")
        case .missing: return V4.pages("priv.missing")
        case .failed: return V4.pages("priv.failed")
        }
    }

    @ViewBuilder private var permissions: some View {
        ForEach([HiPermission.mic, .photos, .camera, .notifications], id: \.self) { p in
            let st = perms.states[p] ?? .notDetermined
            SettingsRow(p.name) {
                if st == .denied || st == .limited {
                    ShButton(permText(st), variant: .ghost, size: .sm) { st == .limited ? perms.manageLimitedPhotos() : perms.openSettings() }
                } else {
                    SettingsValue(permText(st))
                }
            }
            ShSeparator()
        }
        SettingsRow(V4.pages("set.perm.live")) { SettingsValue(perms.liveActivitiesOn ? V4.pages("perm.on") : V4.pages("perm.off")) }
        ShSeparator()
        SettingsRow(V4.pages("set.perm.open")) { ShButton(icon: .externalLink, variant: .ghost, size: .iconSm) { perms.openSettings() }.accessibilityLabel(V4.pages("set.perm.open")) }
    }

    private func permText(_ s: PermState) -> String {
        switch s {
        case .granted: V4.pages("perm.on")
        case .limited: V4.pages("perm.limited")
        case .denied: V4.pages("perm.off")
        case .notDetermined: V4.pages("perm.ask")
        }
    }

    // MARK: Network

    private var network: some View {
        let paired = session.isPaired
        return SettingsGroup(V4.pages("settings.network")) {
            ShItem(variant: .default, size: .xs, action: { paired ? session.menu.openNow(.agents) : session.menu.present(.pair) }) {
                ShItemMedia(.icon(paired ? .wifi : .wifiOff))
                ShItemContent {
                    ShItemTitle(paired ? V4.menu("paired.plain") : V4.menu("unpaired"))
                    if !paired { ShItemDescription(V4.pages("set.network.d")) }
                }
                ShItemActions { Icon(.chevronRight, size: 16).foregroundStyle(Color.sh.mutedForeground) }
            }
            if node.isAvailable {
                ShSeparator()
                ShItem(variant: .default, size: .xs, action: { session.menu.openThisPhone(.hub) }) {
                    ShItemContent {
                        ShItemTitle(V4.node("node.hub.address"))
                        ShItemDescription(node.hubHost.map { "\($0) · \(node.stateSentence)" } ?? V4.node("node.state.none"), lines: 2)
                    }
                    ShItemActions {
                        if node.isReady { ShDot(size: 6) }
                        Icon(.chevronRight, size: 16).foregroundStyle(Color.sh.mutedForeground)
                    }
                }
                ShSeparator()
                SettingsSwitch(label: V4.node("node.policy.ask"), description: nil,
                               isOn: Binding(get: { node.asksAboutNewSenders }, set: { on in Task { await node.setAsksAboutNewSenders(on) } }))
                ShSeparator()
                ShItem(variant: .default, size: .xs, action: { session.menu.openThisPhone(.background) }) {
                    ShItemContent {
                        ShItemTitle(V4.node("bg.title"))
                        ShItemDescription(node.backgroundLine(now: session.now))
                    }
                    ShItemActions { Icon(.chevronRight, size: 16).foregroundStyle(Color.sh.mutedForeground) }
                }
            }
            ShSeparator()
            // Off: say where the node will connect (Release joins the default hub when none is set). On: what happens next.
            SettingsSwitch(label: V4.node("node.enable"), description: V4.node(node.enabled ? "node.enable.d" : "node.enable.hub.d"),
                           isOn: Binding(get: { node.enabled }, set: { on in
                               if on { HarnessHost.shared.enable(hub: session.hub) } else { HarnessHost.shared.disable(hub: session.hub) }
                           }))
        }
    }

    // MARK: Storage（S1）

    private var storageGroup: some View {
        VStack(alignment: .leading, spacing: 20) {
            if storage.loaded && storage.total > 0 {
                ChartWithTable(
                    title: V4.pages("storage.title", PageFormat.bytes(storage.total)),
                    subtitle: V4.pages("storage.legend", storage.unitText),
                    source: V4.pages("insights.source.phone"), index: 0
                ) {
                    VStack(alignment: .leading, spacing: 16) {
                        HiRungBars(rows: storage.rows, unit: storage.unitMB)
                        HiTickGauge(value: storage.shareOfDisk, ticks: 20)
                    }
                } table: {
                    ShTable(columns: [ShTableColumn(title: V4.pages("table.kind")), ShTableColumn(title: V4.pages("table.size"), alignment: .trailing, mono: true)]) {
                        ForEach(storage.parts, id: \.0) { ShTableRow([$0.0, PageFormat.bytes($0.1)]) }
                    }
                }
            }
            SettingsGroup(V4.pages("settings.storage")) {
                SettingsRow(V4.pages("set.backup")) { SettingsValue(V4.pages("set.backup.none")) }
                ShSeparator()
                SettingsRow(V4.pages("storage.cards")) {
                    ShButton(V4.pages("set.cards.removeAll"), variant: .outline, size: .sm) { removingCards = true }
                        .accessibilityIdentifier("settings.cards.removeAll")
                }
                ShSeparator()
                deleted
            }
        }
    }

    private var deleted: some View {
        ShCollapsible(isOpen: $deletedOpen) {
            HStack(spacing: 8) {
                ShFieldLabel(V4.pages("set.deleted"))
                Text("\(stats.trash.count)").hiType(.meta).monospacedDigit().foregroundStyle(Color.sh.mutedForeground)   // lint-ui:allow
                Spacer(minLength: 0)
            }
        } content: {
            if stats.trash.isEmpty {
                Text(V4.pages("set.deleted.none")).hiType(.caption).foregroundStyle(Color.sh.mutedForeground).padding(.bottom, 12)
            } else {
                ShItemGroup(spacing: 2) {
                    ForEach(stats.trash) { m in
                        ShItem(variant: .default, size: .xs) {
                            ShItemContent {
                                ShItemTitle(PageFormat.rowTitle(m, duration: nil))
                                if let at = m.deletedAt { ShItemDescription(PageFormat.relative(at, now: session.now)) }
                            }
                            ShItemActions {
                                ShButton(icon: .refreshCw, variant: .ghost, size: .iconSm) { stats.restore(m, model: session.model); session.refreshToday() }
                                    .accessibilityLabel(V4.pages("set.deleted.restore"))
                                ShButton(icon: .trash, variant: .ghost, size: .iconSm) { purging = m }
                                    .accessibilityLabel(V4.pages("set.deleted.now"))
                            }
                        }
                    }
                }
                .padding(.bottom, 8)
            }
        }
    }

    // MARK: About（S2）

    private var about: some View {
        let info = Bundle.main.infoDictionary
        return SettingsGroup(V4.pages("settings.about")) {
            ShTable(columns: [ShTableColumn(title: V4.pages("table.detail")), ShTableColumn(title: V4.pages("table.value"), alignment: .trailing, mono: true)]) {
                ShTableRow([V4.pages("about.version"), info?["CFBundleShortVersionString"] as? String ?? "–"])
                ShTableRow([V4.pages("about.build"), info?["CFBundleVersion"] as? String ?? "–"])
                ShTableRow([V4.pages("about.model"), UIDevice.current.model])
                ShTableRow([V4.pages("about.answers"), answersName])
            }
            ShSeparator()
            ShItem(variant: .default, size: .xs, action: { session.menu.openLicences() }) {
                ShItemContent { ShItemTitle(V4.pages("about.licences")) }
                ShItemActions { Icon(.chevronRight, size: 16).foregroundStyle(Color.sh.mutedForeground) }
            }
            Image("AgentNetworkWordmark").resizable().renderingMode(.template).scaledToFit().frame(height: 12)
                .foregroundStyle(Color.sh.mutedForeground).frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 12).padding(.horizontal, 8).accessibilityLabel(Text(V4.pages("about.wordmark")))
            Text(V4.pages("set.about.note")).hiType(.caption).foregroundStyle(Color.sh.mutedForeground)
                .padding(.horizontal, 8).padding(.bottom, 4).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var answersName: String {
        switch session.model.settings.modelSource {
        case .builtIn: "DeepSeek"
        case .custom: V4.pages("set.model.own.short")
        case .local: V4.pages("set.model.phone")
        }
    }

    #if DEBUG
    // MARK: Developer（只在 DEBUG；S3「Ask latency」图需要引擎记录耗时，目前没有数据源，见 requests.md）

    private var developer: some View {
        SettingsGroup(V4.pages("settings.developer")) {
            ShTable(columns: [ShTableColumn(title: V4.pages("table.detail")), ShTableColumn(title: V4.pages("table.value"), alignment: .trailing, mono: true)]) {
                ShTableRow([V4.pages("dev.fixture"), DebugScenes.launch.fixture ?? "–"])
                ShTableRow([V4.pages("dev.scene"), DebugScenes.launch.scene ?? "–"])
                ShTableRow([V4.pages("dev.paired"), session.isPaired ? "1" : "0"])
                ShTableRow([V4.pages("dev.notes"), "\(session.entries.count)"])
                ShTableRow([V4.pages("dev.cards"), "\(CardWiring.live?.attemptsToday ?? 0)/\(CardPolicy.dailyCap)"])
            }
            ShSeparator()
            SettingsRow(V4.pages("dev.cards.consider")) {
                ShButton(V4.pages("dev.cards.run"), variant: .outline, size: .sm) {
                    let notes = (try? session.store.vault.recent(limit: 30)) ?? []
                    if let m = notes.first(where: { $0.entry != .agent && !($0.userText ?? "").isEmpty }) { CardTrigger.shared?.considerNow(itemID: m.id) }
                }
                .accessibilityIdentifier("settings.dev.considerLastNote")
            }
            ShSeparator()
            actionButtonDiagnostic
        }
    }

    /// Round 6: what the last Ask Hi press that arrived while Hi was not in front did (the Action Button on the Lock Screen):
    /// the path taken, the audio session's answer, the Live Activity request, and the time to the first audio buffer.
    @ViewBuilder private var actionButtonDiagnostic: some View {
        let _ = rev
        let d = ActionButtonDiagnostic.load()
        ShTable(columns: [ShTableColumn(title: V4.pages("dev.action")), ShTableColumn(title: V4.pages("table.value"), alignment: .trailing, mono: true)]) {
            if let d {
                ShTableRow([V4.pages("dev.action.at"), d.at.formatted(.dateTime.hour().minute().second().locale(.hi))])
                ShTableRow([V4.pages("dev.action.path"), d.path.rawValue])
                ShTableRow([V4.pages("dev.action.state"), "app=\(d.appState) locked=\(d.locked ? 1 : 0) control=\(d.fromControl ? 1 : 0)"])
                ShTableRow([V4.pages("dev.action.session"), d.sessionCode.map { "\(d.sessionStep ?? "") " + ActionButtonDiagnostic.describe(code: $0) } ?? (d.sessionStep ?? "ok")])
                ShTableRow([V4.pages("dev.action.activity"), d.liveActivity ?? "–"])
                ShTableRow([V4.pages("dev.action.audio"), d.firstAudioMs.map { "\($0) ms" } ?? "–"])
                ShTableRow([V4.pages("dev.action.front"), d.foregroundMs.map { "\($0) ms" } ?? (d.foregroundError ?? "–")])
            } else {
                ShTableRow([V4.pages("dev.action.none"), "–"])
            }
        }
        .accessibilityIdentifier("settings.dev.actionButton")
        SettingsSwitch(label: V4.pages("dev.action.force"), description: V4.pages("dev.action.force.d"),
                       isOn: Binding(get: { UserDefaults.standard.bool(forKey: "hi.debug.forceBackgroundListen") },
                                     set: { UserDefaults.standard.set($0, forKey: "hi.debug.forceBackgroundListen"); rev += 1 }))
    }
    #endif
}

// MARK: - 空间占用（S1）

@MainActor @Observable
final class PageStorageModel {
    var loaded = false
    var parts: [(String, Int64)] = []
    var total: Int64 = 0
    var unitMB = 1
    var shareOfDisk = 0.0

    var rows: [(label: String, value: Int)] { parts.map { (label: $0.0, value: Int(($0.1 + 500_000) / 1_000_000)) } }
    var unitText: String { PageFormat.bytes(Int64(unitMB) * 1_000_000) }

    func load(_ session: NoteSession) async {
        let vault = session.store.vault
        let sizes = await Task.detached { () -> (audio: Int64, photos: Int64, screens: Int64, text: Int64) in
            var a: Int64 = 0, p: Int64 = 0, s: Int64 = 0, t: Int64 = 0
            for m in (try? vault.memories(from: .distantPast, to: .distantFuture, limit: 200_000)) ?? [] {
                let assets = m.assets.reduce(Int64(0)) { $0 + Int64($1.bytes) }
                switch m.kind {
                case .voice, .screenNarration: a += assets
                case .photo: p += assets
                case .screenshot: s += assets
                default: p += assets
                }
                t += Int64((m.userText ?? "").utf8.count + (m.contentText ?? "").utf8.count)
            }
            return (a, p, s, t)
        }.value
        let cardBytes = await Task.detached { CardVault(vault: vault).totalBytes() }.value
        parts = [(V4.pages("storage.audio"), sizes.audio), (V4.pages("storage.photos"), sizes.photos),
                 (V4.pages("storage.screens"), sizes.screens), (V4.pages("storage.text"), sizes.text),
                 (V4.pages("storage.cards"), cardBytes)].filter { $0.1 > 0 }
        total = parts.reduce(0) { $0 + $1.1 }
        let maxMB = max(1, rows.map(\.value).max() ?? 1)
        unitMB = [1, 2, 5, 10, 20, 50, 100, 200, 500, 1000].first { (maxMB + $0 - 1) / $0 <= 20 } ?? 1000
        let free = (try? URL(fileURLWithPath: NSHomeDirectory()).resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage) ?? 0
        shareOfDisk = total == 0 ? 0 : Double(total) / Double(max(total, total + free))
        loaded = true
    }
}
