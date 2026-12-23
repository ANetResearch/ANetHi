import HiCore
import HiDesign
import SwiftUI

/// The ANet tab (ia-spec 3.6): Computers (one row per computer, merged from the hub peers, the paired Inboxes and ANet Local), the
/// always visible *Pair a computer*, then Devices (This phone, and the cards and phones of the paired Inboxes). Copy never says
/// "ANet Inbox".
struct ANetTab: View {
    let session: NoteSession
    @State private var directory = ANetDirectory.shared
    @State private var node = NodeModel.shared

    var body: some View {
        let _ = LanguageModel.shared.current
        VStack(spacing: 0) {
            TabHeader(session: session, tab: .anet)
            ScrollView {
                VStack(alignment: .leading, spacing: 32) {
                    computers
                    devices
                }
                .padding(.horizontal, HomeMetrics.contentInset).padding(.top, 8).padding(.bottom, 48)
            }
            .scrollIndicators(.hidden)
            .refreshable { await reload(force: true) }
        }
        // The three tabs stay mounted: the sources and the device groups are read only while this tab is selected, and at most once
        // per `ANetDirectory.reloadInterval` (the root keeps the rows current from memory for the tab dot).
        .task(id: "\(session.menu.tab == .anet)-\(session.entries.count)-\(session.hub?.revision ?? 0)-\(InboxWiring.center?.revision ?? 0)") {
            guard session.menu.tab == .anet else { return }
            await reload(force: false)
        }
    }

    private func reload(force: Bool) async {
        await node.refresh()
        await directory.reload(session, devices: true, force: force)
    }

    // MARK: Computers

    private var computers: some View {
        VStack(alignment: .leading, spacing: 12) {
            PageLabel(V4.shell("anet.computers"))
            if !directory.computers.isEmpty {
                ShItemGroup(spacing: 8) {
                    ForEach(directory.computers) { r in
                        ShItem(variant: .outline, size: .sm, action: { session.menu.openComputer(r.id) }) {
                            ShItemMedia(.icon(r.hubAID != nil && r.inboxAID == nil ? .server : .laptop))
                            ShItemContent {
                                ShItemTitle(r.name)
                                ShItemDescription(ANetDirectory.stateLine(r, now: session.now))
                            }
                            ShItemActions { Icon(.chevronRight, size: 16).foregroundStyle(Color.sh.mutedForeground) }
                        }
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("anet.computer." + r.id)
                    }
                }
            }
            ShButton(V4.shell("anet.pairComputer"), icon: .qrCode, variant: .outline, fill: true) { session.menu.present(.pair) }
                .accessibilityIdentifier("anet.pair")
        }
    }

    // MARK: Devices

    private var devices: some View {
        VStack(alignment: .leading, spacing: 12) {
            PageLabel(V4.shell("anet.devices"))
            ShItemGroup(spacing: 8) {
                ShItem(variant: .outline, size: .sm, action: { session.menu.openThisPhone() }) {
                    ShItemMedia(.icon(.smartphone))
                    ShItemContent {
                        ShItemTitle(V4.shell("anet.thisPhone"))
                        ShItemDescription(thisPhoneLine)
                    }
                    ShItemActions { Icon(.chevronRight, size: 16).foregroundStyle(Color.sh.mutedForeground) }
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("anet.thisPhone")
                ForEach(directory.devices) { d in
                    ShItem(variant: .default, size: .sm) {
                        ShItemMedia(.icon(d.isCard ? .tag : .smartphone))
                        ShItemContent {
                            ShItemTitle(d.name.isEmpty ? d.aid : d.name)
                            if let seen = d.lastSeenAt { ShItemDescription(V4.shell("anet.lastSeen", PageFormat.relative(seen, now: session.now))) }
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    /// "Background on" while the push wake is on; else the node's state; nothing while the node is off.
    private var thisPhoneLine: String {
        guard node.isAvailable else { return V4.node("node.state.none") }
        return HarnessSettings.shared.pushWake ? V4.shell("anet.thisPhone.background") : node.stateSentence
    }
}
