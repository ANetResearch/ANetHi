import HiCore
import HiDesign
import SwiftUI

/// The network rows of This phone (ia-spec 3.6, 3.8): pairing state, the hub address, new senders, Background, and the switch that lets
/// computers reach this phone. Until ia-spec 3.8 they were the Network group of Settings; they leave Settings for the ANet tab, where the
/// This phone screen (lane ia-h1, `ThisPhoneScreen`) shows this group.
struct PhoneNetworkGroup: View {
    let session: NoteSession
    @State private var node = NodeModel.shared

    var body: some View {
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
}
