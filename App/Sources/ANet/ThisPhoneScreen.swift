import HiCore
import HiDesign
import SwiftUI

/// This phone (ia-spec 3.6), pushed from the ANet tab. One screen for what the node, hub and Background drawers showed and for the
/// Network group that left Settings: the phone's ANet node (switch, address, last check, the card a computer adds), its hub address,
/// whether new senders are asked about, and what iOS lets the phone do in the background (the switches *bg.push* and *bg.remind*).
/// `MenuState.thisPhoneAnchor` scrolls to the hub or Background part when a caller asks for it.
struct ThisPhoneScreen: View {
    let session: NoteSession
    @State private var model = NodeModel.shared

    var body: some View {
        let _ = LanguageModel.shared.current
        PushedScreen(session: session) {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 40) {
                        HiTextStack(.title, above: .caption) {
                            HiText(V4.shell("anet.thisPhone"), .title, strong: true).accessibilityAddTraits(.isHeader)
                            HiText(model.isAvailable ? model.stateSentence : V4.node("node.state.none"), .caption, ink: .muted)
                        }
                        HiApprovalsRow(session: session)
                        NodePart(session: session)
                        if model.isAvailable {
                            HubPart(session: session).id(ThisPhonePart.hub)
                            BackgroundPart(session: session).id(ThisPhonePart.background)
                        }
                    }
                    .padding(.horizontal, HomeMetrics.contentInset).padding(.top, 8).padding(.bottom, 48)
                }
                .scrollIndicators(.hidden)
                .task(id: session.menu.thisPhoneAnchor) {
                    guard let part = session.menu.thisPhoneAnchor else { return }
                    try? await Task.sleep(for: .milliseconds(450))
                    withAnimation(Motion.td.smoothOut(Motion.td.slow)) { proxy.scrollTo(part, anchor: .top) }
                    session.menu.thisPhoneAnchor = nil
                }
            }
        }
        .task { await model.refresh() }
    }
}

// MARK: - Approvals for Hi

/// *Approvals for Hi*: opens the approval levels of the agent of this phone (`MenuDrawer.agent`, `AgentDrawer`). Its only way in
/// since the agents page left. Temporary: lane ia-h3 moves the levels to Settings > Hi (`HiApprovalsSection`); the integration then
/// removes this row, `MenuDrawer.agent` and `AgentDrawer`.
private struct HiApprovalsRow: View {
    let session: NoteSession

    var body: some View {
        let _ = session.menu.drawer      // re-read the level when the drawer closes (kept in the shared defaults, not observed)
        let level = AgentTrust.level(for: LocalAgent.trustName)      // 0-3
        ShItemGroup(spacing: 8) {
            ShItem(variant: .outline, size: .sm, action: { session.menu.present(.agent(LocalAgent.trustName)) }) {
                ShItemMedia(.icon(.shieldCheck))
                ShItemContent {
                    ShItemTitle(V4.shell("anet.thisPhone.approvals"))
                    ShItemDescription(V4.shell("anet.trust.\(level)"))
                }
                ShItemActions { Icon(.chevronRight, size: 16).foregroundStyle(Color.sh.mutedForeground) }
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("anet.thisPhone.approvals")
        }
    }
}

// MARK: - The node

/// The node's switch, address, hub, last check and the card the computer adds; then the commands. The forget row is the only
/// destructive thing here.
private struct NodePart: View {
    let session: NoteSession
    @State private var model = NodeModel.shared
    @State private var card: OwnCard?
    @State private var forgetting = false

    var body: some View {
        let st = model.status
        VStack(alignment: .leading, spacing: 24) {
            // Off: say where the node will connect (Release joins the default hub when none is set). On: what happens next.
            SettingsSwitch(label: V4.node("node.enable"), description: V4.node(model.enabled ? "node.enable.d" : "node.enable.hub.d"),
                           isOn: Binding(get: { model.enabled }, set: { on in
                               if on { HarnessHost.shared.enable(hub: session.hub) } else { HarnessHost.shared.disable(hub: session.hub) }
                           }))
            if model.isAvailable {
                ShField(V4.node("node.address")) {
                    if let aid = st.aid ?? card?.aid { AddressText(aid: aid, copyLabel: V4.node("node.copy")) }
                    else { Text(V4.node("node.state.none")).hiType(.caption).foregroundStyle(Color.sh.mutedForeground) }
                }
                ShField(V4.node("node.lastChecked"), value: model.lastChecked.map { PageFormat.relative($0, now: session.now) } ?? V4.node("bg.never"))
                if let until = st.keysValidThrough {
                    ShField(V4.node("node.keysValid"), value: PageFormat.dayShort(until))
                }
                if st.inboundHeld > 0 {
                    ShField(V4.node("node.held"), value: "\(st.inboundHeld)")
                }
                SettingsSwitch(label: V4.node("node.policy.ask"), description: nil,
                               isOn: Binding(get: { model.asksAboutNewSenders }, set: { on in Task { await model.setAsksAboutNewSenders(on) } }))
                if let card { cardSection(card) }
                ShButton(V4.node("node.checkNow"), variant: .outline, loading: model.checking, fill: true) { Task { await model.checkNow() } }
                ShButton(V4.node("node.forgetHub"), variant: .ghost) { forgetting = true }
                    .padding(.leading, -12)
                    .disabled(model.status.hubURL == nil)
            }
        }
        .task { card = await model.ownCard() }
        .shAlertDialog(
            isPresented: $forgetting, title: V4.node("node.forget.q"), description: V4.node("node.forget.d"), cancel: V4.pages("common.cancel"),
            action: ShAlertAction(V4.node("node.forgetHub"), role: .destructive) { Task { await model.forgetHub(); card = await model.ownCard() } })
    }

    private func cardSection(_ c: OwnCard) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HiTextStack(.caption, above: .caption) {
                PageLabel(V4.node("node.card"))
                Text(V4.node("node.card.d")).hiType(.caption).foregroundStyle(Color.sh.mutedForeground).fixedSize(horizontal: false, vertical: true)
            }
            QRCodeView(text: c.uri, side: 168)
            CommandRow(caption: V4.node("pair.cmd.trust"), command: c.trustCommand)
            CommandRow(caption: V4.node("pair.cmd.admit"), command: c.admitCommand)
        }
    }
}

/// What a pairing step says on a computer row.
enum PairingText {
    static func line(_ p: PairingState) -> String {
        switch p {
        case .invited: V4.node("pair.wait")
        case .awaitingTrust: V4.node("pair.notyet")
        case .active: V4.node("node.state.ready")
        case .refused: V4.node("node.state.offline")
        }
    }
}

// MARK: - The hub address

/// Hub address (spec 5.2): one input, validated by `HubURLPolicy` (https; http only to the local network in DEBUG).
private struct HubPart: View {
    let session: NoteSession
    @State private var model = NodeModel.shared
    @State private var text = ""
    @State private var invalid = false
    @State private var busy = false
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HiTextStack(.caption, above: .caption) {
                PageLabel(V4.node("node.hub.address"))
                Text(V4.node("node.hub.d")).hiType(.caption).foregroundStyle(Color.sh.mutedForeground).fixedSize(horizontal: false, vertical: true)
            }
            ShInput(HubDefaults.url().absoluteString, text: $text, invalid: invalid, focus: $focused)
                .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                .onChange(of: text) { _, _ in invalid = false }
                .onSubmit { save() }
            if invalid { ShFieldError(V4.node("node.hub.invalid")) }
            if model.status.hubURL != nil {
                ShField(V4.node("node.hub.status")) {
                    Text(model.stateSentence).hiType(.caption).foregroundStyle(Color.sh.mutedForeground)
                }
                .accessibilityElement(children: .combine)
            }
            ShButton(V4.node("node.hub.save"), variant: .default, loading: busy, fill: true) { save() }
                .disabled(text.trimmingCharacters(in: .whitespaces).isEmpty)
        }
        .onAppear {
            // The hub in use, or the default (the production hub) as a starting point: one tap on Save when it is the right one.
            if text.isEmpty { text = (model.status.hubURL ?? HubDefaults.url()).absoluteString }
            #if DEBUG
            if DebugScenes.launch.scene == "hub-drawer-invalid" { text = "ftp://nope"; invalid = true }
            #endif
        }
    }

    private func save() {
        guard !busy else { return }
        let raw = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: raw.contains("://") ? raw : "https://" + raw), (try? HubURLPolicy.validate(url)) != nil else {
            invalid = true; Haptics.error(); return
        }
        busy = true
        focused = false
        Task {
            do { try await model.configureHub(url); Haptics.success() }
            catch { invalid = true; Haptics.error() }
            busy = false
        }
    }
}

// MARK: - Background

/// Background (spec 5.2, 4.4): what iOS lets this phone do while the app is closed, said plainly. Copy order is section order: a status
/// line, the two switches, one button, then paragraphs.
private struct BackgroundPart: View {
    let session: NoteSession
    @State private var model = NodeModel.shared
    @State private var remind = HarnessSettings.shared.remind
    @State private var pushWake = HarnessSettings.shared.pushWake
    @State private var systemOff = false
    @State private var lowPower = false

    var body: some View {
        let off = systemOff || !model.residency.backgroundRefreshAvailable
        VStack(alignment: .leading, spacing: 20) {
            PageLabel(V4.node("bg.title"))
            para(V4.node("bg.body"), foreground: true)
            HStack(spacing: 8) {
                Icon(off ? .circleAlert : .clock, size: 16).foregroundStyle(Color.sh.mutedForeground)
                Text(statusLine(off: off)).hiType(.caption, strong: true).foregroundStyle(Color.sh.foreground)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
            // The wake first: it is what keeps a task going; its paragraph sits under it and ends with what reminders add.
            ShSwitch(isOn: Binding(get: { pushWake }, set: { setPushWake($0) }), label: V4.node("bg.push"))
            para(V4.node("bg.push.d"))
            ShSwitch(isOn: Binding(get: { remind }, set: { setRemind($0) }), label: V4.node("bg.remind"))
            // With an ANet Inbox paired the phone takes silent wakes only (`PushCenter.topics`): the reminder is the app's own.
            if InboxWiring.center?.isPaired == true { para(V4.node("bg.remind.inbox")) }
            if off || lowPower {
                if lowPower { para(V4.node("bg.lowpower")) }
                ShButton(V4.node("bg.openSettings"), variant: .outline, size: .sm) { BackgroundEnvironment.openSettings() }
            }
            // One explanation in five paragraphs: the caption paragraph gap, not the block spacing.
            HiTextStack(paragraphs: .caption) {
                para(V4.node("bg.unlock"))
                para(V4.node("bg.shortcut"))
                para(V4.node("bg.giveup"))
                para(V4.node("bg.offline"))
                para(V4.node("bg.quiet"))
            }
        }
        .onAppear {
            systemOff = BackgroundEnvironment.refreshStatusOff
            lowPower = BackgroundEnvironment.lowPower
            #if DEBUG
            if DebugScenes.launch.scene == "bg-drawer-off" { systemOff = true }
            #endif
        }
    }

    private func statusLine(off: Bool) -> String {
        if off { return V4.node("bg.off") }
        return model.backgroundLine(now: session.now)
    }

    private func para(_ s: String, foreground: Bool = false) -> some View {
        Text(s).hiType(.caption, script: .of(s)).foregroundStyle(foreground ? Color.sh.foreground : Color.sh.mutedForeground)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// The permission is asked only now, when the switch goes on (spec 4.1a item 5).
    private func setRemind(_ on: Bool) {
        remind = on
        HarnessSettings.shared.remind = on
        guard on else { PushCenter.shared.settingsChanged(); return }
        Task {
            let ok = await HarnessHost.notifier.requestAuthorization()
            if !ok { remind = false; HarnessSettings.shared.remind = false }
            PushCenter.shared.settingsChanged()           // visible notifications use the relay's `alert` topic
        }
    }

    /// On by default (`HarnessSettings.pushWake`). On registers this phone's Apple push token with the hub's relay; off withdraws it.
    private func setPushWake(_ on: Bool) {
        pushWake = on
        HarnessSettings.shared.pushWake = on
        PushCenter.shared.settingsChanged()
    }
}
