import HiCore
import HiDesign
import SwiftUI

/// Settings: the computers paired through ANet Local (phase 4.4), beside the paired ANet Inboxes. Each row gives the computer's name,
/// where it is, when it was paired and the Inbox adopted with it. Remove opens a confirmation in place; it removes the adopted Inbox
/// only when the owner turns that on there (off by default). The page shows the group while a computer is paired (`LocalComputers.rows`).
struct LocalComputersGroup: View {
    let session: NoteSession
    var model: LocalComputers = .shared
    @State private var confirming: String?
    @State private var alsoInbox = false
    @State private var busy = false

    var body: some View {
        let _ = LanguageModel.shared.current
        SettingsGroup(V4.node("local.settings.title")) {
            ForEach(Array(model.rows.enumerated()), id: \.element.id) { i, r in
                if i > 0 { ShSeparator() }
                row(r)
                if confirming == r.id { confirm(r) }
            }
        }
        #if DEBUG
        .task { if DebugScenes.launch.scene == "settings-computers-confirm" { confirming = model.rows.first?.id } }
        #endif
    }

    private func row(_ r: LocalComputers.Row) -> some View {
        ShItem(variant: .default, size: .xs) {
            ShItemMedia(.icon(.laptop))
            ShItemContent {
                ShItemTitle(r.name)
                if !r.host.isEmpty { ShItemDescription(r.host) }
                ShItemDescription(V4.node("local.settings.paired", PageFormat.dayYear(r.pairedAt)))
                if let inbox = model.inbox(of: r) { ShItemDescription(V4.node("local.settings.inbox", inbox.name)) }
                if model.failed == r.id { ShItemDescription(V4.node("local.settings.failed")) }
            }
            if confirming != r.id {
                ShItemActions {
                    ShButton(V4.node("local.settings.remove"), variant: .ghost, size: .sm) { alsoInbox = false; confirming = r.id }
                }
            }
        }
    }

    private func confirm(_ r: LocalComputers.Row) -> some View {
        VStack(alignment: .leading, spacing: ShSpace.s4) {
            HiTextStack(.callout, above: .caption) {
                HiText(V4.node("local.settings.confirm", r.name), .callout, strong: true).accessibilityAddTraits(.isHeader)
                HiText(V4.node("local.settings.confirm.d"), .caption, ink: .muted)
            }
            if let inbox = model.inbox(of: r) {
                ShSwitch(isOn: $alsoInbox, label: V4.node("local.settings.confirm.inbox", inbox.name),
                         description: V4.node(alsoInbox ? "local.settings.confirm.inbox.on" : "local.settings.confirm.inbox.off"))
            }
            HStack(spacing: 8) {
                Spacer(minLength: 0)
                ShButton(V4.home("action.cancel"), variant: .outline, size: .sm) { confirming = nil }
                ShButton(V4.node("local.settings.remove"), variant: .destructive, size: .sm) { remove(r) }
                    .disabled(busy)
            }
        }
        .padding(.vertical, ShSpace.s3).padding(.horizontal, 12)       // the rows' own inset (`ShItem` size xs)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func remove(_ r: LocalComputers.Row) {
        busy = true
        let also = alsoInbox
        Task {
            let ok = await model.remove(r, alsoInbox: also)
            busy = false
            if ok { confirming = nil; session.hub?.reload(); session.refreshToday() }
        }
    }
}
