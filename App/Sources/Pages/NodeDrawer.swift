import HiCore
import HiDesign
import SwiftUI

/// "This phone" (spec 5.1): the node's address, hub, last check, the card the computer adds, and the two commands.
/// One column, no boxes inside; the forget row is the only destructive thing here.
struct NodeDrawer: View {
    let session: NoteSession
    @State private var model = NodeModel.shared
    @State private var card: OwnCard?
    @State private var forgetting = false
    @State private var unpairing: PeerInfo?

    var body: some View {
        let _ = LanguageModel.shared.current
        let st = model.status
        VStack(spacing: 0) {
            ShDrawerHeader {
                ShDrawerTitle(V4.node("node.title"))
                ShDrawerDescription(model.stateSentence)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    ShField(V4.node("node.address")) {
                        if let aid = st.aid ?? card?.aid { AddressText(aid: aid, copyLabel: V4.node("node.copy")) }
                        else { Text(V4.node("node.state.none")).hiType(.caption).foregroundStyle(Color.sh.mutedForeground) }
                    }
                    ShField(V4.node("node.hub")) { hubRow }
                    ShField(V4.node("node.lastChecked")) { value(model.lastChecked.map { PageFormat.relative($0, now: session.now) } ?? V4.node("bg.never")) }
                    if let until = st.keysValidThrough {
                        ShField(V4.node("node.keysValid")) { value(PageFormat.dayShort(until)) }
                    }
                    if st.inboundHeld > 0 {
                        ShField(V4.node("node.held")) { value("\(st.inboundHeld)") }
                    }
                    if !model.computers.isEmpty { computers }
                    if let card { cardSection(card) }
                    forgetRow
                }
                .padding(.horizontal, HomeMetrics.contentInset).padding(.bottom, 24)
            }
            .scrollIndicators(.hidden)
            ShDrawerFooter {
                ShButton(V4.node("node.checkNow"), variant: .outline, loading: model.checking, fill: true) { Task { await model.checkNow() } }
            }
        }
        .task { await model.refresh(); card = await model.ownCard() }
        .shAlertDialog(
            isPresented: $forgetting, title: V4.node("node.forget.q"), description: V4.node("node.forget.d"), cancel: V4.pages("common.cancel"),
            action: ShAlertAction(V4.node("node.forgetHub"), role: .destructive) { Task { await model.forgetHub(); card = await model.ownCard() } })
        .shAlertDialog(
            isPresented: Binding(get: { unpairing != nil }, set: { if !$0 { unpairing = nil } }),
            title: V4.node("node.unpair.q", unpairing?.name ?? ""), description: V4.node("node.unpair.d"), cancel: V4.pages("common.cancel"),
            action: ShAlertAction(V4.node("node.unpair", unpairing?.name ?? ""), role: .destructive) {
                if let p = unpairing { Task { await model.unpair(aid: p.aid); await session.hub?.refreshAgents() } }
                unpairing = nil
            })
    }

    private func value(_ s: String) -> some View {
        Text(s).hiType(.caption, script: .of(s)).foregroundStyle(Color.sh.foreground).fixedSize(horizontal: false, vertical: true)
    }

    private var hubRow: some View {
        ShItem(variant: .outline, size: .xs, action: { session.menu.present(.hub) }) {
            ShItemContent { ShItemTitle(model.hubHost ?? V4.node("node.state.none")) }
            ShItemActions { Icon(.chevronRight, size: 16).foregroundStyle(Color.sh.mutedForeground) }
        }
    }

    private var computers: some View {
        VStack(alignment: .leading, spacing: 8) {
            PageLabel(V4.node("node.computers"))
            ShItemGroup(spacing: 4) {
                ForEach(model.computers) { p in
                    ShItem(variant: .default, size: .xs) {
                        ShItemMedia(.icon(.laptop))
                        ShItemContent {
                            ShItemTitle(p.name)
                            ShItemDescription(PairingText.line(p.pairing))
                        }
                        ShItemActions {
                            ShButton(icon: .trash, variant: .ghost, size: .iconSm) { unpairing = p }
                                .accessibilityLabel(V4.node("node.unpair", p.name))
                        }
                    }
                }
            }
        }
    }

    private func cardSection(_ c: OwnCard) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            PageLabel(V4.node("node.card"))
            Text(V4.node("node.card.d")).hiType(.caption).foregroundStyle(Color.sh.mutedForeground).fixedSize(horizontal: false, vertical: true)
            QRCodeView(text: c.uri, side: 168)
            CommandRow(caption: V4.node("pair.cmd.trust"), command: c.trustCommand)
            CommandRow(caption: V4.node("pair.cmd.admit"), command: c.admitCommand)
        }
    }

    private var forgetRow: some View {
        ShButton(V4.node("node.forgetHub"), variant: .ghost) { forgetting = true }
            .foregroundStyle(Color.sh.destructive)
            .padding(.leading, -12)
            .disabled(model.status.hubURL == nil)
    }
}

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
