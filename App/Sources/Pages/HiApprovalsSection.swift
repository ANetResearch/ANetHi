import HiCore
import HiDesign
import SwiftUI

/// Settings > Hi > *Approvals for Hi* (ia-spec 3.8): the approval levels of the agent of this phone, in words (never "T0" to "T3";
/// ia-spec 3.6). The same rules as a computer's agent (`TrustChange`): lowering is free, the routine level asks once, acting without
/// asking needs Face ID, a scope and an end time (at most 24 hours). Stored per agent by `AgentTrust`, under the phone agent's name.
struct HiApprovalsSection: View {
    let session: NoteSession
    private let name = LocalAgent.trustName
    @State private var level = 1
    @State private var raising: Int?
    @State private var t3Setup = false
    @State private var scope: Set<ActionCategory> = [.send]
    @State private var duration: TimeInterval = 3600
    @State private var unavailable = false
    @State private var t3Until: Date?

    private var displayName: String { V4.pages("local.title") }

    var body: some View {
        let _ = LanguageModel.shared.current
        VStack(alignment: .leading, spacing: 8) {
            PageLabel(V4.pages("settings.hi.approvals"))
            if t3Setup { t3Section } else { levels }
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
                        ForEach(0..<4, id: \.self) { l in
                            if l > 0 { ShSeparator() }
                            ShItem(variant: .default, size: .xs, action: { request(l) }) {
                                ShItemMedia(.icon(l == level ? .circleCheck : .circleDashed))
                                ShItemContent {
                                    ShItemTitle(V4.pages("trust.s\(l)"))
                                    if l == 3, level == 3, let until = t3Until { ShItemDescription(V4.pages("trust.t3.until", PageFormat.time(until))) }
                                }
                            }
                            .accessibilityAddTraits(l == level ? .isSelected : [])
                            .accessibilityIdentifier("settings.hi.approvals.\(l)")
                        }
                    }
                }
            }
            HiTextStack(paragraphs: .caption) {
                if unavailable {
                    Text(V4.pages("trust.t3.unavailable")).hiType(.caption).foregroundStyle(Color.sh.mutedForeground)
                }
                Text(V4.pages("trust.never")).hiType(.caption).foregroundStyle(Color.sh.mutedForeground)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // Acting without asking: after Face ID, the scope and the end time (no level 3 without an end).
    private var t3Section: some View {
        VStack(alignment: .leading, spacing: 20) {
            ShField(V4.pages("trust.scope")) {
                ShToggleGroupMulti(selection: $scope, items: Self.scopeItems, variant: .outline, size: .default)
            }
            ShField(V4.pages("trust.expiry")) {
                ShToggleGroup(selection: $duration, items: Self.expiryItems, variant: .outline, size: .default)
            }
            Text(V4.pages("trust.never")).hiType(.caption).foregroundStyle(Color.sh.mutedForeground).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                ShButton(V4.pages("common.cancel"), variant: .ghost) { Motion.animate { t3Setup = false } }
                Spacer(minLength: 0)
                ShButton(V4.pages("common.confirm"), variant: .default) { grantT3() }
                    .disabled(scope.isEmpty)
            }
        }
    }

    static var scopeItems: [(ActionCategory, String, LucideIcon?)] {
        ActionCategory.allCases.map { c in
            switch c {
            case .send: (c, V4.pages("scope.send"), nil)
            case .calendar: (c, V4.pages("scope.calendar"), nil)
            case .files: (c, V4.pages("scope.files"), nil)
            }
        }
    }
    static var expiryItems: [(TimeInterval, String, LucideIcon?)] {
        [(3600, V4.pages("dur.1h"), nil), (8 * 3600, V4.pages("dur.8h"), nil), (24 * 3600, V4.pages("dur.24h"), nil)]
    }

    /// The key of the end time of level 3 (the same key as a computer's agent).
    static func expKey(_ name: String) -> String { "agent.t3exp." + name }

    private func request(_ new: Int) {
        guard new != level else { return }
        unavailable = false
        switch TrustChange.from(TrustLevel(clamping: level), to: TrustLevel(clamping: new)) {
        case .free: apply(new)
        case .confirm: raising = new
        case .strong:
            guard DeviceAuth.isAvailable else { unavailable = true; return }
            let reason = V4.pages("trust.faceid", displayName)
            Task {
                if await DeviceAuth.system(reason) { Motion.animate { t3Setup = true } } else { Haptics.error() }
            }
        }
    }

    private func apply(_ new: Int) {
        Motion.animate(Motion.td.smoothOut(Motion.td.fast)) { level = new; t3Setup = false }
        AgentTrust.set(new, for: name)
        if new < 3 { HiSharedDefaults.store.removeObject(forKey: Self.expKey(name)); t3Until = nil }
        if new >= 2 { Haptics.success() } else { Haptics.tap() }
    }

    private func grantT3() {
        let expiry = TrustGrant.clampedExpiry(from: session.now, duration: duration)
        AgentTrust.set(3, for: name)
        HiSharedDefaults.store.set(expiry, forKey: Self.expKey(name))
        HiSharedDefaults.store.set(scope.map(\.rawValue).sorted(), forKey: "agent.t3scope." + name)
        Motion.animate(Motion.td.smoothOut(Motion.td.fast)) { level = 3; t3Setup = false; t3Until = expiry }
        Haptics.success()
    }

    /// On appearing: an expired level 3 returns to "ask before changes" (level 1).
    private func normalize() {
        var l = AgentTrust.level(for: name)
        if l == 3, let exp = HiSharedDefaults.store.object(forKey: Self.expKey(name)) as? Date {
            if exp <= session.now { AgentTrust.set(1, for: name); l = 1 } else { t3Until = exp }
        }
        level = l
    }
}
