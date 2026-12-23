import HiCore
import HiDesign
import SwiftUI

/// *Approvals for its agent* (ia-spec 3.6): the four approval levels of an agent (`AgentTrust`, levels 0-3) in words, never "T0-T3".
/// The rules of `TrustChange` hold: lowering is free, level 2 is confirmed once, level 3 takes Face ID, then a scope and an end time
/// (at most 24 hours). Used by the computer screen for a hub agent and, with `LocalAgent.trustName`, for the agent of this phone
/// (Settings > Hi, lane ia-h3; until then `AgentDrawer`, opened from This phone).
struct AgentApprovals: View {
    let session: NoteSession
    /// The name the level is kept under (`AgentTrust.level(for:)`).
    let name: String
    /// The name shown in the confirmation and the Face ID reason.
    let displayName: String
    var title: String = V4.shell("anet.computer.approvals")

    @State private var level = 1
    @State private var raising: Int?
    @State private var t3Setup = false
    @State private var scope: Set<ActionCategory> = [.send]
    @State private var duration: TimeInterval = 3600
    @State private var unavailable = false
    @State private var t3Until: Date?

    var body: some View {
        let _ = LanguageModel.shared.current
        Group {
            if t3Setup { t3Section } else { levels }
        }
        .task { normalize() }
        .shAlertDialog(
            isPresented: Binding(get: { raising != nil }, set: { if !$0 { raising = nil } }),
            title: V4.pages("trust.raise.q", displayName), description: V4.pages("trust.t2.d"), cancel: V4.pages("common.cancel"),
            action: ShAlertAction(V4.pages("common.confirm")) { if let r = raising { apply(r) }; raising = nil })
    }

    private var levels: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                MorphIcon(level >= 2 ? .lockOpen : .lock, size: 16).foregroundStyle(Color.sh.mutedForeground)
                PageLabel(title)
            }
            ShToggleGroup(selection: Binding(get: { level }, set: { request($0) }), items: Self.levelItems, variant: .outline, size: .default)
                .accessibilityIdentifier("anet.trust")
            HiTextStack(paragraphs: .caption) {
                if level == 3, let until = t3Until {
                    Text(V4.pages("trust.t3.until", PageFormat.time(until))).hiType(.caption).foregroundStyle(Color.sh.mutedForeground)
                }
                if unavailable {
                    Text(V4.pages("trust.t3.unavailable")).hiType(.caption).foregroundStyle(Color.sh.mutedForeground)
                }
                Text(V4.shell("anet.trust.never")).hiType(.caption).foregroundStyle(Color.sh.mutedForeground)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if level >= 2 {
                ShButton(V4.pages("trust.takeback"), variant: .ghost) { apply(1) }
                    .padding(.leading, -12)
            }
        }
    }

    // Level 3: after Face ID, the scope and the end time (at most 24 hours; never permanent).
    private var t3Section: some View {
        VStack(alignment: .leading, spacing: 20) {
            PageLabel(title)
            ShField(V4.pages("trust.scope")) {
                ShToggleGroupMulti(selection: $scope, items: Self.scopeItems, variant: .outline, size: .default)
            }
            ShField(V4.pages("trust.expiry")) {
                ShToggleGroup(selection: $duration, items: Self.expiryItems, variant: .outline, size: .default)
            }
            Text(V4.shell("anet.trust.never")).hiType(.caption).foregroundStyle(Color.sh.mutedForeground).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                ShButton(V4.pages("common.cancel"), variant: .ghost) { Motion.animate { t3Setup = false } }
                Spacer(minLength: 0)
                ShButton(V4.pages("common.confirm"), variant: .default) { grantT3() }
                    .disabled(scope.isEmpty)
            }
        }
    }

    /// The four levels in words (ia-spec 6.13 `anet.trust.0` to `anet.trust.3`).
    static var levelItems: [(Int, String, LucideIcon?)] { (0...3).map { ($0, V4.shell("anet.trust.\($0)"), nil) } }
    static var scopeItems: [(ActionCategory, String, LucideIcon?)] { ActionCategory.allCases.map { ($0, scopeName($0), nil) } }
    static var expiryItems: [(TimeInterval, String, LucideIcon?)] {
        [(3600, V4.pages("dur.1h"), nil), (8 * 3600, V4.pages("dur.8h"), nil), (24 * 3600, V4.pages("dur.24h"), nil)]
    }

    static func scopeName(_ c: ActionCategory) -> String {
        switch c {
        case .send: V4.pages("scope.send")
        case .calendar: V4.pages("scope.calendar")
        case .files: V4.pages("scope.files")
        }
    }

    // MARK: Rules (`TrustChange`: lowering is free; level 2 is confirmed once; level 3 = Face ID + scope + end time)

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

    static func expKey(_ name: String) -> String { "agent.t3exp." + name }

    /// On appear: an expired level 3 returns to level 1.
    private func normalize() {
        var l = AgentTrust.level(for: name)
        if l == 3 {
            if let exp = HiSharedDefaults.store.object(forKey: Self.expKey(name)) as? Date {
                if exp <= session.now { AgentTrust.set(1, for: name); l = 1 } else { t3Until = exp }
            }
        }
        level = l
        #if DEBUG
        if DebugScenes.launch.scene == "trust-t3-scope" { t3Setup = true }
        if DebugScenes.launch.scene == "trust-confirm-t2" { raising = 2 }
        #endif
    }
}

/// The agent of this phone: its state and its approval levels, in a drawer. Lane ia-h3 moves the levels to Settings > Hi
/// (`AgentApprovals` with `LocalAgent.trustName`).
struct AgentDrawer: View {
    let session: NoteSession
    let name: String

    var body: some View {
        let _ = LanguageModel.shared.current
        VStack(spacing: 0) {
            ShDrawerHeader {
                ShDrawerTitle(V4.pages("local.title"))
                ShDrawerDescription(V4.pages(session.localAgent.isAvailable ? "local.state.ready" : "local.state.needs"))
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    Text(V4.pages("local.how")).hiType(.caption).foregroundStyle(Color.sh.mutedForeground).fixedSize(horizontal: false, vertical: true)
                    AgentApprovals(session: session, name: name, displayName: V4.pages("local.title"), title: V4.pages("trust.title"))
                }
                .padding(.horizontal, HomeMetrics.contentInset).padding(.bottom, 32)
            }
            .scrollIndicators(.hidden)
        }
    }
}
