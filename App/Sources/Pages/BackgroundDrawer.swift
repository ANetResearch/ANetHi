import HiCore
import HiDesign
import SwiftUI

/// Background (spec 5.2, 4.4): what iOS lets this phone do while the app is closed, said plainly. Copy order is section order.
/// No boxes inside (lesson F12 of Doc15): a status line, one switch, one button, then paragraphs.
struct BackgroundDrawer: View {
    let session: NoteSession
    @State private var model = NodeModel.shared
    @State private var remind = HarnessSettings.shared.remind
    @State private var pushWake = HarnessSettings.shared.pushWake
    @State private var systemOff = false
    @State private var lowPower = false

    var body: some View {
        let _ = LanguageModel.shared.current
        let off = systemOff || !model.residency.backgroundRefreshAvailable
        VStack(spacing: 0) {
            ShDrawerHeader { ShDrawerTitle(V4.node("bg.title")) }
            ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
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
                    if InboxWiring.center?.isPaired == true { para(V4.node("bg.remind.inbox")).id("bg-remind-inbox") }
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
                .padding(.horizontal, HomeMetrics.contentInset).padding(.bottom, 32)
            }
            .scrollIndicators(.hidden)
            #if DEBUG
            .task {
                guard DebugScenes.launch.scene == "bg-drawer-inbox" else { return }
                try? await Task.sleep(for: .milliseconds(600))
                proxy.scrollTo("bg-remind-inbox", anchor: .center)
            }
            #endif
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
