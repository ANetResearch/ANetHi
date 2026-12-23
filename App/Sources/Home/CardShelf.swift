import HiCore
import HiDesign
import SwiftUI

/// Today's watercolor cards on Home (doc 31, 1.1 to 1.8): one row pinned to the top of the Stage zone, oldest left, newest right.
/// An overlay: the Stage content stays bottom-anchored and never moves for it. The shelf only rests on paper nobody needs;
/// the live thing always wins (fit rule with hysteresis), and it fades out while you write, record, approve, or a drawer / the menu is open.
struct CardShelf: View {
    let session: NoteSession
    /// Stage zone frame (global).
    let zone: CGRect
    /// The occupant's own frame (global), before the zone stretches it, and the occupant it was measured for.
    let content: OccupantFrame
    /// The owner scrolled up into Home's history (round 6): the shelf belongs to the present, so it steps aside.
    var away = false

    @Environment(\.dynamicTypeSize) private var dts
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.locale) private var locale
    /// One `caption` line box (18 Latin / 20 CJK, doc 35), scaled with the text size.
    private var titleLine: CGFloat { HiFont.lineBox(.caption, script: .of(locale), size: dts) }
    /// The occupant (identity key) the fit rule hid the shelf for; nil = the fit rule allows the shelf.
    @State private var hiddenFor: String?
    @State private var seen = CardSeen()
    @State private var menuFor: String?
    @State private var noteHeight: CGFloat = 0
    @State private var rowFrame: CGRect = .zero
    #if DEBUG
    @State private var probe = ShelfProbe()
    #endif

    private var stage: StageState { session.stage }
    private var store: (any CardStore)? { CardStores.shared.current }

    // MARK: Tiers (1.2)

    /// 3 cards up to `.xxLarge`; 2 from `.xxxLarge`.
    private var count: Int { dts >= .xxxLarge ? 2 : 3 }
    /// No titles from `.accessibility2` (pictures do not scale); the title stays in the VoiceOver label.
    private var showsTitles: Bool { dts < .accessibility2 }
    private var side: CGFloat { HomeMetrics.cardSide(width: zone.width > 0 ? zone.width : 428) }

    private var cards: [HiCard] { Array((store?.today ?? []).filter { $0.state != .failed }.suffix(count)) }
    private var showsNote: Bool { store?.needsPrivacyNote == true && !cards.isEmpty }

    /// `cardsTop + side + cardTitleGap + titleLine + cardsToContent` (+ 8 + note height with the privacy line).
    private var reserve: CGFloat {
        HomeMetrics.cardsTop + side + (showsTitles ? HomeMetrics.cardTitleGap + titleLine : 0) + HomeMetrics.cardsToContent
            + (showsNote ? HomeMetrics.cardsNoteGap + noteHeight : 0)
    }

    private var streaming: Bool {
        switch stage.occupant {
        case .answer(let a): if case .thinking = a.phase { true } else { a.phase == .streaming }
        case .run(let r): r.phase == .working
        default: false
        }
    }

    /// Another tab or a pushed screen covers the Home root (the sidebar menu of before, ia-spec 3.1).
    private var menuShowing: Bool { session.menu.tab != .home || !session.menu.homePath.isEmpty }

    /// Every condition of 1.1 except "has cards".
    private var allowed: Bool {
        !stage.occupant.isRecording && !stage.occupant.isApproval
            && session.trimmedDraft.isEmpty && !session.isComposerFocused
            && hiddenFor == nil
            && !menuShowing && stage.topDrawer == nil
            && session.menu.drawer == nil
            && !away
    }

    private var visible: Bool { store != nil && !cards.isEmpty && allowed }

    #if DEBUG
    /// Which conditions of `allowed` (and the store / cards) hide the shelf, for the probe.
    private var hiddenReasons: [String] {
        var r: [String] = []
        if store == nil { r.append("store") }
        if cards.isEmpty { r.append("noCards") }
        if stage.occupant.isRecording { r.append("recording") }
        if stage.occupant.isApproval { r.append("approval") }
        if !session.trimmedDraft.isEmpty { r.append("draft") }
        if session.isComposerFocused { r.append("focused") }
        if hiddenFor != nil { r.append("hiddenFor") }
        if menuShowing { r.append("menu") }
        if stage.topDrawer != nil { r.append("drawer") }
        if session.menu.drawer != nil { r.append("menuDrawer") }
        if away { r.append("away") }
        return r.isEmpty ? ["-"] : r
    }
    #endif

    var body: some View {
        let _ = LanguageModel.shared.current
        let shown = visible
        ZStack(alignment: .topLeading) {
            if store != nil {
                VStack(alignment: .leading, spacing: HomeMetrics.cardsNoteGap) {
                    row
                    if showsNote { privacyLine.transition(.opacity) }
                }
                .padding(.top, HomeMetrics.cardsTop)
                .padding(.leading, HomeMetrics.contentInset)
                .opacity(shown ? 1 : 0)
                .allowsHitTesting(shown)
                .accessibilityHidden(!shown)
                // Opacity only, so it stays under Reduce Motion too (1.4 "same (no movement)").
                .animation(Motion.td.easeInOut(Motion.td.quick), value: shown)
            }
            #if DEBUG
            probeView(shown: shown)
            #endif
        }
        .onChange(of: fitInput, initial: true) { _, f in updateFit(f) }
        .onChange(of: scenePhase) { _, p in if p == .active { seen.activated { CardStores.shared.current?.today ?? [] } } }
        .onChange(of: cards.map { "\($0.id):\($0.state.rawValue)" }, initial: true) { _, _ in seen.observe(cards) }
        // The one-time privacy line leaves on the owner's next act after the first card is ready (1.6.1): send, open the menu, record.
        // Only the owner's own acts count, never a scene or the system changing the Stage.
        .onChange(of: session.router.outcome?.id) { _, id in if id != nil { noteActed() } }
        .onChange(of: stage.occupant.isRecording) { _, r in if r { noteActed() } }
        .onChange(of: session.menu.tab) { _, t in if t != .home { noteActed() } }
        #if DEBUG
        .task(id: session.entries.count) { (store as? FixtureCardStore)?.bind(session) }
        .onChange(of: CardSceneState.shared.openMenuIndex, initial: true) { _, i in
            guard let i, i < cards.count else { return }
            menuFor = cards[i].id
            CardSceneState.shared.openMenuIndex = nil
        }
        #endif
    }

    // MARK: Row

    private var row: some View {
        HStack(alignment: .top, spacing: HomeMetrics.cardGap) {
            ForEach(Array(cards.enumerated()), id: \.element.id) { i, card in
                tile(card, index: i)
                    .transition(reduce
                        ? AnyTransition.opacity.animation(Motion.td.easeInOut(Motion.td.quick))
                        : .asymmetric(
                            insertion: AnyTransition.blurFade(blur: Motion.td.blur3, dy: Motion.td.d12).animation(Motion.td.smoothOut(Motion.td.verySlow)),
                            removal: .blurFade(blur: Motion.td.blur2, dy: Motion.td.d8)))
            }
        }
        // Reduce Motion: arrival and removal are a 150 ms opacity fade (1.4), not an instant cut.
        .animation(reduce ? Motion.td.easeInOut(Motion.td.quick) : Motion.td.smoothOut(0.3), value: cards.map(\.id))
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { rowFrame = $0 }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(V4.home("card.shelf.a11y"))
        .accessibilityIdentifier("home.cards")
    }

    private func tile(_ card: HiCard, index i: Int) -> some View {
        CardTile(card: card, side: side, titleLine: titleLine, showsTitles: showsTitles, titleLines: 1,
                 reveals: seen.contains(card.id), animates: visible,
                 identifier: "home.card.\(i)", menuOpen: menuBinding(card.id),
                 onTap: { noteActed(); CardActions.tap(card, session: session) },
                 onRemove: { CardActions.remove(card, session: session) })
        #if DEBUG
            .background { titleMeasure(card) }
        #endif
    }

    private func menuBinding(_ id: String) -> Binding<Bool> {
        Binding(get: { menuFor == id }, set: { menuFor = $0 ? id : (menuFor == id ? nil : menuFor) })
    }

    private var privacyLine: some View {
        HiText(V4.home("card.privacy.once"), .caption)
            .frame(width: max(0, zone.width - 2 * HomeMetrics.contentInset), alignment: .leading)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { noteHeight = $0 }
            .accessibilityIdentifier("home.cards.privacy")
    }

    // MARK: Fit rule (1.1)

    private var fitInput: CardFit.Input {
        CardFit.Input(occupant: stage.occupant.identityKey, measured: content.key, content: content.rect.height, zone: zone.height,
                      reserve: reserve, streaming: streaming)
    }

    private func updateFit(_ f: CardFit.Input) {
        hiddenFor = CardFit.hiddenFor(after: hiddenFor, f)
        #if DEBUG
        probe.record(fitHidden: hiddenFor != nil, streaming: f.streaming)
        #endif
    }

    private func noteActed() {
        guard let s = store, s.needsPrivacyNote, s.today.contains(where: { $0.state == .ready }) else { return }
        s.privacyNoteShown()
    }

    // MARK: Debug probe (UI tests read geometry and state from it)

    #if DEBUG
    @ViewBuilder private func titleMeasure(_ card: HiCard) -> some View {
        if showsTitles {
            Text(MarkdownPlain.line(card.title)).hiType(.caption, script: .of(card.title)).lineLimit(1).fixedSize().hidden()
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { probe.titleWidths[card.id] = $0 }
        }
    }

    private func probeView(shown: Bool) -> some View {
        let truncated = cards.filter { (probe.titleWidths[$0.id] ?? 0) > side + 0.5 }.count
        let value = [
            "visible=\(shown ? 1 : 0)", "count=\(shown ? cards.count : 0)", "side=\(Int(side))", "titles=\(showsTitles ? 1 : 0)",
            "zoneTop=\(Int(zone.minY.rounded()))", "rowTop=\(Int(rowFrame.minY.rounded()))", "rowBottom=\(Int(rowFrame.maxY.rounded()))",
            "contentTop=\(Int((zone.maxY - content.rect.height).rounded()))", "reserve=\(Int(reserve.rounded()))",
            "fitHides=\(probe.fitHides)", "showsWhileStreaming=\(probe.showsWhileStreaming)", "trunc=\(truncated)",
            "drawer=\(stage.topDrawer?.id ?? "-")", "note=\(showsNote ? 1 : 0)",
            "urls=" + cards.map { $0.imageURL?.lastPathComponent ?? "-" }.joined(separator: ","),
            "items=" + cards.map(\.itemID).joined(separator: ","),
            "corrections=\(session.router.log.records().count)",
            "why=" + hiddenReasons.joined(separator: ","),
        ].joined(separator: " ")
        return Color.clear.frame(width: 1, height: 1)
            .accessibilityElement(children: .ignore)
            .accessibilityIdentifier("home.cards.probe")
            .accessibilityValue(value)
            .allowsHitTesting(false)
    }
    #endif
}

#if DEBUG
/// Counters for the hysteresis UI test: how often the fit rule hid the shelf, and whether it ever came back while streaming.
@MainActor @Observable
final class ShelfProbe {
    var fitHides = 0
    var showsWhileStreaming = 0
    var titleWidths: [String: CGFloat] = [:]
    @ObservationIgnored private var wasHidden = false
    func record(fitHidden: Bool, streaming: Bool) {
        if fitHidden && !wasHidden { fitHides += 1 }
        if !fitHidden && wasHidden && streaming { showsWhileStreaming += 1 }
        wasHidden = fitHidden
    }
}
#endif

/// The fit rule (doc 31, 1.1) as a pure function: hide the shelf when `content + reserve > zone`. Once hidden for an occupant it comes
/// back only when the occupant changes, or when that occupant is no longer streaming **and** leaves `cardsHysteresis` of slack.
/// Right after the occupant changes, the measured height still belongs to the previous one (`measured != occupant`): nothing is
/// decided until the new occupant has been measured, so a short answer after a tall one does not inherit the hide.
nonisolated enum CardFit {
    struct Input: Equatable {
        /// `StageOccupant.identityKey` now.
        var occupant: String
        /// The occupant the height was measured for.
        var measured: String
        var content: CGFloat
        var zone: CGFloat
        var reserve: CGFloat
        var streaming: Bool
    }

    /// The occupant the fit rule hides the shelf for after this input (nil = the fit rule allows the shelf).
    static func hiddenFor(after hidden: String?, _ f: Input) -> String? {
        guard f.zone > 0 else { return hidden }
        var h = hidden
        if let x = h, x != f.occupant { h = nil }
        guard f.measured == f.occupant else { return h }
        if h != nil {
            if !f.streaming, f.content + f.reserve <= f.zone - HomeMetrics.cardsHysteresis { h = nil }
        } else if f.content + f.reserve > f.zone {
            h = f.occupant
        }
        return h
    }
}

/// One card: the picture, and its title one line under it (Moments: up to `titleLines`). Tap and long-press (0.4 s) as doc 31 1.5;
/// VoiceOver gets the same two actions by name. Shared by the shelf and Moments.
struct CardTile: View {
    let card: HiCard
    let side: CGFloat
    var radius: CGFloat = ShRadius.xl
    let titleLine: CGFloat
    let showsTitles: Bool
    let titleLines: Int
    let reveals: Bool
    let animates: Bool
    let identifier: String
    @Binding var menuOpen: Bool
    let onTap: () -> Void
    let onRemove: () -> Void

    @State private var longPressed = false

    private var store: (any CardStore)? { CardStores.shared.current }
    private var washPause: Double? {
        #if DEBUG
        DebugScenes.pauseFraction("wash")
        #else
        nil
        #endif
    }

    var body: some View {
        Button(action: tapped) {
            VStack(alignment: .leading, spacing: HomeMetrics.cardTitleGap) {
                ShPictureCard(state: card.state, imageURL: card.imageURL, palette: card.palette, seed: card.id, side: side, radius: radius,
                              reveals: reveals, animates: animates, washPause: washPause)
                if showsTitles {
                    Text(MarkdownPlain.line(card.title))      // a model-written line: never raw markers
                        .hiType(.caption, script: .of(card.title))
                        .foregroundStyle(Color.sh.mutedForeground)
                        .lineLimit(titleLines)
                        .truncationMode(.tail)
                        .multilineTextAlignment(.leading)
                        .frame(width: side, height: titleLine * CGFloat(titleLines), alignment: .topLeading)
                }
            }
        }
        .buttonStyle(ShPictureCardPressStyle())
        .simultaneousGesture(LongPressGesture(minimumDuration: 0.4).onEnded { _ in
            longPressed = true
            HiHaptics.impactLight()
            menuOpen = true
        })
        .accessibilityLabel(CardActions.label(card))
        .accessibilityIdentifier(identifier)
        .accessibilityActions {
            // Offered whenever the menu shows the item; when painting is not possible now it says why (the sighted reason label, 1.5).
            if card.state != .painting { Button(V4.home("card.paintAgain")) { CardActions.paintAgainByVoiceOver(card) } }
            Button(V4.home("card.remove")) { onRemove() }
        }
        .shDropdownMenu(isPresented: $menuOpen, anchor: .trigger) { menuItems }
        .onChange(of: menuOpen) { _, open in if !open { longPressed = false } }
    }

    private func tapped() {
        if longPressed { longPressed = false; return }
        onTap()
    }

    @ViewBuilder private var menuItems: some View {
        if card.state != .painting {
            let a = store?.availability ?? .off
            if let reason = CardActions.reason(a) {
                ShDropdownMenuLabel(reason).accessibilityIdentifier("card.menu.reason")
            }
            ShDropdownMenuItem(icon: .refreshCw, title: V4.home("card.paintAgain")) { CardActions.paintAgain(card) }
                .disabled(a != .ready)
                .opacity(a == .ready ? 1 : 0.5)
                .accessibilityIdentifier("card.menu.paintAgain")
        }
        ShDropdownMenuItem(icon: .x, title: V4.home("card.remove")) { onRemove() }
            .accessibilityIdentifier("card.menu.remove")
    }
}
