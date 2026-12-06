import AppIntents
import HiCore
import HiDesign
import SwiftUI

// Views of the agent-presence Live Activity (docs/design/harness/17-agent-presence.md).
// Rendered by the Widgets extension and by the debug gallery in the app (same code, so the gallery shows what ships).
//
// Motion rules (a Live Activity animates only between two updates the app sends: built-in transitions and content transitions with
// a stated animation, under two seconds; nothing runs between updates):
//   - the step line is a ticker (`PresenceTicker`): each new step pushes the old one up and out, in the expanded island and on the
//     Lock Screen only, never in the compact island;
//   - the island mark (`PresenceMark`) moves on two state changes only (owner approval 2026-12-05): a nod when the run needs you,
//     a gentle bounce when it is done. Built-in scale transitions on the branches of a `switch` over `PresenceMarkBeat`;
//     every other update leaves it still. The Lock Screen smiley never moves;
//   - an explicit `.id` only with a String value. With an enum (`.id(state)`) the system cross-faded the view on EVERY update, even when
//     nothing changed (iPhone 18 Pro Max simulator, 2026-12-06: the white mark dipped to grey at each step update; the same view with no
//     id, or with a String id, did not). The mark's motion hangs on the branches of a `switch`, the ticker on `.id(text)`;
//   - the state word, place, count and bar keep `contentTransition`;
//   - nothing loops. A "working" state is a state, not an animation. Reduce Motion: opacity only, the mark does not move.
// Colour rules: the smiley keeps its own colours. Interface red (`Color.anet.accentRed`) appears only as a 6 pt dot beside the
// "Needs attention" label (`PresenceState.usesAccent`); all other states use the neutral shadcn ink ladder.
// Icon sizes: ICON-STD v1 allows 12 / 16 / 20 / 24 / 28 only (scripts/lint-icons.sh scans Shared and Extensions too). Any other size,
// 10, 11 and 14 included, trips the Icon assert, and in the widget extension that kills the island (device crash 2026-12-05).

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

/// Glyph + state word (lock screen and expanded island).
struct PresenceStateBadge: View {
    let state: PresenceState
    /// false in the expanded island: its trailing region is about 135 pt on an iPhone 18 Pro Max, and "Needs attention" after a glyph was cut
    /// to "Needs attenti..." (simulator, 2026-12-06). The word says the state; the compact glyph is one tap away.
    var showsGlyph = true
    var body: some View {
        HStack(spacing: 6) {
            if state.usesAccent { PresenceAccentDot() }
            if showsGlyph { Icon(state.glyph, size: 16).foregroundStyle(Color.sh.mutedForeground) }
            Text(verbatim: hiL(state.labelKey)).hiType(.caption).foregroundStyle(Color.sh.foreground).lineLimit(1)
                .minimumScaleFactor(showsGlyph ? 1 : 0.85)
                .contentTransition(.opacity)
        }
        // The expanded trailing region clipped the last letter at its edge: keep a few points off it.
        .padding(.trailing, showsGlyph ? 0 : 4)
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
                (Text(verbatim: hiL("Last update") + " ") + Text(updatedAt, style: .time)).hiType(.caption).foregroundStyle(Color.sh.mutedForeground).lineLimit(1)
            } else {
                Text(verbatim: Self.text(for: place, state: state) + (others <= 0 ? "" : shortOthers ? " · +\(others)" : " · " + String(format: hiL("and %lld more"), locale: .hi, others)))
                    .hiType(.caption).foregroundStyle(Color.sh.mutedForeground).lineLimit(1)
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
                .hiType(.meta).monospacedDigit().foregroundStyle(Color.sh.mutedForeground)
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
                    Text(verbatim: state.taskTitle).hiType(.callout, strong: true, script: .of(state.taskTitle)).foregroundStyle(Color.sh.foreground).lineLimit(1)
                    if !state.stepLine.isEmpty {
                        PresenceTicker(text: state.stepLine, role: .caption, strong: false, lineLimit: 2).foregroundStyle(Color.sh.mutedForeground)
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

/// Compact trailing: ONE 16 pt state glyph, nothing else (no dot, no text: the compact island must stay as narrow as a system one; the
/// needs-attention keyline and the glyph already say "waiting for you" there). The expanded badge and the Lock Screen keep the red dot.
struct PresenceCompactTrailing: View {
    let state: PresenceState
    /// Pinned by PresenceTests: a glyph no wider than the leading mark keeps the pill symmetric and narrow.
    static let glyphSize: CGFloat = 16
    var body: some View {
        Icon(state.glyph, size: Self.glyphSize).foregroundStyle(Color.sh.foreground)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: hiL(state.labelKey)))
            .presenceIsland()
    }
}

/// When the island mark moves (doc 31 4.4). Only a change of beat animates; updates within one beat (a new step, progress) leave it still.
enum PresenceMarkBeat: Hashable {
    case still
    /// Entering needs-attention: a nod. Anchored at its top, the face grows 12 % downward (the chin dips) and settles back past its size.
    case needsYou
    /// Entering completed: a gentle bounce. Anchored at its tail, the face hops up 12 % and lands.
    case done

    init(_ state: PresenceState) {
        switch state {
        case .needsAttention: self = .needsYou
        case .completed: self = .done
        case .thinking, .working, .delegating, .waiting, .paused, .failed: self = .still
        }
    }

    /// Insertion: the motion of this beat, from LARGER to rest, fully opaque. Removal: none (the old mark goes at once).
    /// Why this shape (iPhone 18 Pro Max simulator, 2026-12-06): the system stops drawing a Live Activity transition a few frames before
    /// its end and keeps that frame until the next update. An offset left the mark 0.5-1.1 pt off its place, a fade left a grey or doubled
    /// mark, a grow-in from smaller left it 3 % small. Shrinking in from 112 % ends at most about 1.5 % large: invisible.
    var transition: AnyTransition {
        switch self {
        case .still: .identity
        case .needsYou: .asymmetric(insertion: .scale(scale: 1.12, anchor: .top), removal: .identity)
        case .done: .asymmetric(insertion: .scale(scale: 1.12, anchor: .bottom), removal: .identity)
        }
    }

    /// A fixed-duration curve (transitions.dev "bounce", cubic-bezier 0.34, 1.36, 0.64, 1, 0.5 s): the small overshoot is what makes it a
    /// nod or a bounce rather than a resize.
    var animation: Animation {
        switch self {
        case .still: Motion.td.smoothOut(Motion.td.fast)
        case .needsYou, .done: Motion.td.bounce(Motion.td.verySlow)
        }
    }
}

/// The island mark: the FULL light face (white body, black network lines and eyes; owner approval 2026-12-05) in compact leading,
/// minimal and expanded leading. `AnetSmiley(face: .island)` never draws the small mark.
/// Size: the compact pill is 36.7 pt high; 20 pt plus its 1/4 clear space (5 pt) above and below is 30 pt, so it fits with room to
/// spare. Width: each side of the compact pill grows by (content + 7.3 pt), at least 23.4 pt; this mark (2 + 20) and the 16 pt glyph make
/// the pill 147 pt on the iPhone 18 Pro Max simulator, narrower than before (149 working, 158.7 needs attention) and than a plain system
/// timer activity (163). `compactInset` moves it right, away from the pill's rounded end, so no corner node meets the curve.
struct PresenceMark: View {
    /// Pinned by PresenceTests (placement table, doc 31 4.3).
    static let size: CGFloat = 20
    static let expandedSize: CGFloat = 28
    static let face: AnetSmiley.Face = .island
    /// Extra leading inset in compact leading only (minimal is a circle and centres the mark itself). The system already starts the region
    /// 7.3 pt from the pill's end; 2 more keep the corner of the mark's box 4.8 pt inside the 18.35 pt end radius (the drawn corner is
    /// rounded about 1 pt further in, so its 5 pt clear space holds; the old 24 pt mark was 2 pt inside).
    static let compactInset: CGFloat = 2

    let state: PresenceState
    var size: CGFloat = Self.size
    var inset: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let beat = reduceMotion ? PresenceMarkBeat.still : PresenceMarkBeat(state)
        // One branch per beat: a change of beat removes the old mark and inserts the new one with that beat's motion; any other update keeps
        // the same branch, so the mark stays put (no enum `.id`: see the motion rules at the top of this file).
        ZStack {
            switch beat {
            case .still: mark.transition(PresenceMarkBeat.still.transition)
            case .needsYou: mark.transition(PresenceMarkBeat.needsYou.transition)
            case .done: mark.transition(PresenceMarkBeat.done.transition)
            }
        }
        .animation(beat.animation, value: beat)
        .padding(.leading, inset)
    }

    private var mark: some View { AnetSmiley(size: size, face: Self.face, clearSpace: false) }
}

/// The step line as a ticker: a new step pushes the old one up and out (transitions.dev "Text states swap": 4 pt, blur 2), a little
/// slower than in the app so it reads as a rotation. Expanded island and Lock Screen only; the compact island never shows text.
/// Keyed by the text itself (a String id: stable across updates, so an update with the same step moves nothing). Driven by the updates the
/// bridge already sends (at most one step change per 5 s, `PresenceCoalescer`); no extra payload. Reduce Motion: a cross-fade.
struct PresenceTicker: View {
    let text: String
    /// Expanded island: `callout` strong, one line (doc 35). Lock Screen: `caption` muted, two lines.
    var role: HiType = .callout
    var strong = true
    var lineLimit = 1
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack(alignment: .leading) {
            Text(verbatim: text).hiType(role, strong: strong, script: .of(text)).lineLimit(lineLimit)
                .frame(maxWidth: .infinity, alignment: .leading)
                .id(text)
                .transition(reduceMotion ? .opacity : .tdTextSwap)
        }
        .clipped()
        .animation(reduceMotion ? .linear(duration: Motion.td.quick) : Motion.td.smoothOut(Motion.td.medium), value: text)
    }
}

/// Expanded bottom region: ONE line (the step ticker; the title when there is no step), progress, then place and controls on one line.
/// The badge in the trailing region already says the state, so "Working on your task" above "Searching your notes" was a second line that
/// pushed the region past the 160 pt the system shows (measured 204 pt for needs attention in the gallery before this change).
struct PresenceExpandedBottom: View {
    let state: AgentPresenceAttributes.ContentState
    var isStale = false
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            PresenceTicker(text: state.stepLine.isEmpty ? state.taskTitle : state.stepLine)
            if let p = state.progress, state.state != .needsAttention { PresenceProgress(progress: p) }
            PresenceFooter(state: state, isStale: isStale, compact: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .presenceIsland()
    }
}
