import HiCore
import HiDesign
import SwiftUI

/// Settings > Hi > *Approvals for Hi* (ia-spec 3.8): the approval levels of the agent of this phone, in words (never "T0" to "T3";
/// ia-spec 3.6). Hi offers levels 0 to 2 only: `LocalAgent` caps the runs of Hi at level 2 (acting without asking needs Face ID for
/// each task and is never a default), so level 3 would have no effect here. Lowering is free; the routine level asks once
/// (`TrustChange`). Stored per agent by `AgentTrust`, under the phone agent's name.
struct HiApprovalsSection: View {
    let session: NoteSession
    private let name = LocalAgent.trustName
    @State private var level = 1
    @State private var raising: Int?

    /// The highest level offered for Hi: the cap of `LocalAgent.production`.
    static let cap = 2
    /// The levels shown, lowest first.
    static var offered: [Int] { Array(0...cap) }

    private var displayName: String { V4.pages("local.title") }

    var body: some View {
        let _ = LanguageModel.shared.current
        VStack(alignment: .leading, spacing: 8) {
            PageLabel(V4.pages("settings.hi.approvals"))
            levels
        }
        .task { normalize() }
        .shAlertDialog(
            isPresented: Binding(get: { raising != nil }, set: { if !$0 { raising = nil } }),
            title: V4.pages("trust.raise.q", displayName), description: V4.pages("trust.t2.d"), cancel: V4.pages("common.cancel"),
            action: ShAlertAction(V4.pages("common.confirm")) { if let r = raising { apply(r) }; raising = nil })
    }

    private var levels: some View {
        VStack(alignment: .leading, spacing: 8) {
            ShItem(variant: .outline, size: .xs) {
                ShItemContent {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Self.offered, id: \.self) { l in
                            if l > 0 { ShSeparator() }
                            ShItem(variant: .default, size: .xs, action: { request(l) }) {
                                ShItemMedia(.icon(l == level ? .circleCheck : .circleDashed))
                                ShItemContent {
                                    ShItemTitle(V4.pages("trust.s\(l)"))
                                }
                            }
                            .accessibilityAddTraits(l == level ? .isSelected : [])
                            .accessibilityIdentifier("settings.hi.approvals.\(l)")
                        }
                    }
                }
            }
            Text(V4.pages("trust.never")).hiType(.caption).foregroundStyle(Color.sh.mutedForeground)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func request(_ new: Int) {
        guard new != level, new <= Self.cap else { return }
        switch TrustChange.from(TrustLevel(clamping: level), to: TrustLevel(clamping: new)) {
        case .free: apply(new)
        case .confirm: raising = new
        case .strong: break              // level 3 is not offered for Hi
        }
    }

    private func apply(_ new: Int) {
        let l = min(new, Self.cap)
        Motion.animate(Motion.td.smoothOut(Motion.td.fast)) { level = l }
        AgentTrust.set(l, for: name)
        if l >= 2 { Haptics.success() } else { Haptics.tap() }
    }

    /// On appearing: a level above the cap (stored by an earlier version) is shown and kept as the cap, the level the runs use.
    private func normalize() {
        let stored = AgentTrust.level(for: name)
        if stored > Self.cap { AgentTrust.set(Self.cap, for: name) }
        level = min(stored, Self.cap)
    }
}
