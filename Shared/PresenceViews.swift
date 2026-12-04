import AppIntents
import HiCore
import HiDesign
import SwiftUI

// Views of the agent-presence Live Activity (docs/design/harness/17-agent-presence.md).
// Rendered by the Widgets extension and by the debug gallery in the app (same code, so the gallery shows what ships).
//
// Motion rules (Live Activities ignore custom SwiftUI animation curves; the system animates content changes itself):
//   - only `contentTransition` and `.transition(.opacity)` on the surrounding UI (state badge, step line, count, bar);
//   - the smiley has no transition, no id, no scale, no rotation, no tint: it is the one constant on the card;
//   - nothing loops. A "working" state is a state, not an animation.
// Colour rules: the smiley keeps its own colours. Interface red (`Color.anet.accentRed`) appears only as a 6 pt dot beside the
// "Needs attention" label (`PresenceState.usesAccent`); all other states use the neutral shadcn ink ladder.

// MARK: Island surface

extension View {
    /// The Dynamic Island is always black: render its content in the dark scheme with the dark foreground, whatever the system appearance.
    func presenceIsland() -> some View {
        environment(\.colorScheme, .dark).foregroundStyle(Color.sh.foreground)
    }
}

// MARK: Small parts

/// 6 pt interface-red dot. Used only for `PresenceState.needsAttention`.
struct PresenceAccentDot: View {
    var body: some View { Circle().fill(Color.anet.accentRed).frame(width: 6, height: 6).accessibilityHidden(true) }
}

/// Lucide glyph of a state at ICON-STD size 16; the accent dot precedes it for Needs attention.
struct PresenceGlyph: View {
    let state: PresenceState
    var body: some View {
        HStack(spacing: 4) {
            if state.usesAccent { PresenceAccentDot() }
            Icon(state.glyph, size: 16).foregroundStyle(Color.sh.foreground)
        }
        .id(state)
        .transition(.opacity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: hiL(state.labelKey)))
    }
}

/// Glyph + state word (lock screen and expanded island).
struct PresenceStateBadge: View {
    let state: PresenceState
    var body: some View {
        HStack(spacing: 6) {
            if state.usesAccent { PresenceAccentDot() }
            Icon(state.glyph, size: 16).foregroundStyle(Color.sh.mutedForeground)
            Text(verbatim: hiL(state.labelKey)).font(.shMono(.xs)).foregroundStyle(Color.sh.foreground).lineLimit(1)
                .contentTransition(.opacity)
        }
        .id(state)
        .transition(.opacity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: hiL(state.labelKey)))
    }
}

/// Where the work happens, in one line. When the activity is stale the app has not updated it for a while, so say so instead of implying it is live.
struct PresencePlaceLine: View {
    let place: PresencePlace
    let updatedAt: Date
    var isStale = false
    /// Other unfinished runs behind the one shown (one activity for the agent, D6).
    var others = 0
    /// The state shown: "resumes later" is only true for a run that waits for iOS, not for one that waits for the owner.
    var state: PresenceState = .waiting
    /// "· +2" instead of "· and 2 more" when the line has to share its row with buttons.
    var shortOthers = false

    static func text(for place: PresencePlace, state: PresenceState = .waiting) -> String {
        switch place.kind {
        case .phone: hiL("On this iPhone")
        case .background: hiL("In the background")
        case .remote: String(format: hiL("On %@"), locale: .hi, place.name ?? hiL("another computer"))
        case .suspended:
            // Paused, waiting for an answer, or ended: nothing resumes by itself, so the card does not promise it.
            switch state {
            case .paused, .needsAttention, .completed, .failed: hiL("Saved on this iPhone")
            case .thinking, .working, .delegating, .waiting: hiL("Saved, resumes later")
            }
        }
    }

    var icon: LucideIcon { place.kind == .remote ? .laptop : .smartphone }

    var body: some View {
        HStack(spacing: 6) {
            Icon(icon, size: 12).foregroundStyle(Color.sh.mutedForeground)
            if isStale {
                (Text(verbatim: hiL("Last update") + " ") + Text(updatedAt, style: .time)).font(.shMono(.xs)).foregroundStyle(Color.sh.mutedForeground).lineLimit(1)
            } else {
                Text(verbatim: Self.text(for: place, state: state) + (others <= 0 ? "" : shortOthers ? " · +\(others)" : " · " + String(format: hiL("and %lld more"), locale: .hi, others)))
                    .font(.shMono(.xs)).foregroundStyle(Color.sh.mutedForeground).lineLimit(1)
                    .contentTransition(.opacity)
            }
        }
    }
}

/// Progress as a hairline (lieflat style: 1 pt track, 2 pt capsule fill) plus `done/total` with numeric transition.
struct PresenceProgress: View {
    let progress: AgentPresenceAttributes.ContentState.Progress
    var body: some View {
        HStack(spacing: 8) {
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.sh.border).frame(height: 1)
                    Capsule().fill(Color.sh.foreground).frame(width: g.size.width * (progress.fraction ?? 0), height: 2)
                }
                .frame(maxHeight: .infinity)
            }
            .frame(height: 8)
            Text(verbatim: "\(progress.done)/\(progress.total)")
                .font(.shMono(.xs)).monospacedDigit().foregroundStyle(Color.sh.mutedForeground)
                .contentTransition(.numericText())
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: String(format: hiL("Step %lld of %lld"), locale: .hi, progress.done, progress.total)))
    }
}

/// Pause / Resume / Stop (and Deny / Allow once for a low or medium risk approval). High risk and the end states get no buttons here:
/// the card itself opens the run (`widgetURL`).
struct PresenceControlsRow: View {
    let state: AgentPresenceAttributes.ContentState

    var body: some View {
        HStack(spacing: 6) {
            if state.isStopArmed {
                // Two-tap Stop (doc 17 s7.4): one thing at a time. The armed card shows only the confirming button; it disarms by itself after
                // a few seconds. Ink, not red: red only means "something is waiting for you".
                Button(intent: StopPresenceIntent(runID: state.runID, confirm: true)) { label(.stop, "Tap again to stop") }
                    .buttonStyle(.sh(.default, size: .sm))
                    .accessibilityLabel(Text(verbatim: hiL("Stop task, keeps finished steps")))
            } else {
                buttons
            }
        }
    }

    @ViewBuilder private var buttons: some View {
        if state.state == .needsAttention {
            if let id = state.approvalID, state.risk < 2 {
                Button(intent: ApprovalDecisionIntent(approvalID: id, allow: false)) { Text(verbatim: hiL("Deny")) }.buttonStyle(.sh(.outline, size: .sm))
                Button(intent: ApprovalDecisionIntent(approvalID: id, allow: true)) { Text(verbatim: hiL("Allow once")) }.buttonStyle(.sh(.default, size: .sm))
            } else {
                // A question, a risk 2 approval, or Allow once switched off in Settings: the decision happens in the app.
                Link(destination: state.deepLink) { Text(verbatim: hiL(state.approvalID != nil ? "Open Hi to review" : "Open Hi")) }.buttonStyle(.sh(.default, size: .sm))
            }
        }
        let c = state.visibleControls
        if c.contains(.resume) {
            Button(intent: ResumePresenceIntent(runID: state.runID)) { label(.play, "Resume") }.buttonStyle(.sh(.default, size: .sm))
        }
        if c.contains(.pause) {
            Button(intent: PausePresenceIntent(runID: state.runID)) { label(.pause, "Pause") }.buttonStyle(.sh(.outline, size: .sm))
        }
        if c.contains(.stop) {
            Button(intent: StopPresenceIntent(runID: state.runID)) { label(.stop, "Stop") }.buttonStyle(.sh(.outline, size: .sm))
        }
    }

    private func label(_ icon: LucideIcon, _ key: String) -> some View {
        HStack(spacing: 6) { Icon(icon, size: 12); Text(verbatim: hiL(key)).lineLimit(1).fixedSize() }
    }
}

/// Place on the left, controls on the right, on ONE line whenever possible: a Live Activity is cut above 160 pt (expanded and Lock Screen),
/// so before wrapping the "and N more" goes, then (in the island) the place line itself. Needs attention shows only its buttons: what is asked
/// matters there, not where.
struct PresenceFooter: View {
    let state: AgentPresenceAttributes.ContentState
    var isStale = false
    /// The expanded island: never wrap, drop the place line instead.
    var compact = false
    var body: some View {
        if state.state == .needsAttention && !isStale {
            PresenceControlsRow(state: state).fixedSize()
        } else {
            ViewThatFits(in: .horizontal) {
                row(others: state.othersCount)
                if state.othersCount > 0 { row(others: state.othersCount, short: true) }   // D6: how many others exist stays on the card
                if state.othersCount > 0 { row(others: 0) }
                if compact {
                    HStack { Spacer(minLength: 0); PresenceControlsRow(state: state).fixedSize() }
                } else {
                    VStack(alignment: .leading, spacing: 8) {
                        place(others: state.othersCount)
                        PresenceControlsRow(state: state)
                    }
                }
            }
        }
    }

    private func place(others: Int, short: Bool = false) -> PresencePlaceLine {
        PresencePlaceLine(place: state.place, updatedAt: state.updatedAt, isStale: isStale, others: others, state: state.state, shortOthers: short)
    }

    private func row(others: Int, short: Bool = false) -> some View {
        HStack(alignment: .center, spacing: 8) {
            place(others: others, short: short).fixedSize()
            Spacer(minLength: 8)
            PresenceControlsRow(state: state).fixedSize()
        }
    }
}

// MARK: Lock screen / banner

struct PresenceLockView: View {
    let attrs: AgentPresenceAttributes
    let state: AgentPresenceAttributes.ContentState
    var isStale = false

    /// 28 keeps the full mark; light appearance = light face (doc 31 4.3). Pinned by PresenceTests.
    static let smileySize: CGFloat = 28
    static let smileyFace: AnetSmiley.Face = .auto

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                AnetSmiley(size: Self.smileySize, face: Self.smileyFace, clearSpace: false)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: state.taskTitle).font(.sh(.sm, .medium)).foregroundStyle(Color.sh.foreground).lineLimit(1)
                    if !state.stepLine.isEmpty {
                        Text(verbatim: state.stepLine).font(.sh(.sm)).foregroundStyle(Color.sh.mutedForeground).lineLimit(2)
                            .contentTransition(.opacity)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                PresenceStateBadge(state: state.state)
            }
            // Waiting for the owner: the question is the point, not how far the run got.
            if let p = state.progress, state.state != .needsAttention { PresenceProgress(progress: p) }
            PresenceFooter(state: state, isStale: isStale)
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
    }
}

// MARK: Dynamic Island

/// Compact trailing: one state glyph.
struct PresenceCompactTrailing: View {
    let state: PresenceState
    var body: some View { PresenceGlyph(state: state).presenceIsland() }
}

/// Compact leading and minimal: the smiley alone, 24 pt, which draws the simplified small mark (doc 31 4.3; the island pill is 37 pt high,
/// so the vertical clear space is 6.5 pt). The face is passed as `.dark` explicitly: the island is always black, whatever the environment says.
struct PresenceMark: View {
    /// Pinned by PresenceTests (placement table, doc 31 4.3).
    static let size: CGFloat = 24
    static let face: AnetSmiley.Face = .dark
    var body: some View { AnetSmiley(size: Self.size, face: Self.face, clearSpace: false) }
}

/// Expanded bottom region: ONE line (the step; the title when there is no step), progress, then place and controls on one line.
/// The badge in the trailing region already says the state, so "Working on your task" above "Searching your notes" was a second line that
/// pushed the region past the 160 pt the system shows (measured 204 pt for needs attention in the gallery before this change).
struct PresenceExpandedBottom: View {
    let state: AgentPresenceAttributes.ContentState
    var isStale = false
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            let line = state.stepLine.isEmpty ? state.taskTitle : state.stepLine
            Text(verbatim: line).font(.sh(.sm, .medium)).lineLimit(1)
                .contentTransition(.opacity)
            if let p = state.progress, state.state != .needsAttention { PresenceProgress(progress: p) }
            PresenceFooter(state: state, isStale: isStale, compact: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .presenceIsland()
    }
}
