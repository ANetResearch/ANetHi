import HiCore
import HiDesign
import SwiftUI

/// Moments (doc 31, 1.7): "your own Discover". Every day with cards, newest first, one `LazyVStack` section per day (headers not pinned).
/// A day is a small/large rhythm of squares: Block A = one large tile and a column of two small ones (mirrored on odd days),
/// Row B = up to three small tiles. Tap and long-press as on Home (a tap first returns Home); each tile also has a visible More. The
/// page is the Moments segment of the Memory tab (ia-spec 3.7). Availability shows only in the empty state.
struct MomentsPage: View {
    let session: NoteSession

    var body: some View {
        let _ = LanguageModel.shared.current
        PageScaffold(session: session, title: V4.menu("moments")) {
            MomentsContent(session: session)
        }
    }
}

/// The scrolling days (or the empty state), under the page header.
private struct MomentsContent: View {
    let session: NoteSession

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduce
    @State private var width: CGFloat = 0
    @State private var seen = CardSeen()
    @State private var menuFor: String?

    private var store: (any CardStore)? { CardStores.shared.current }
    private var days: [CardDay] { store?.days.filter { !$0.cards.isEmpty } ?? [] }

    var body: some View {
        let _ = LanguageModel.shared.current
        Group {
            ScrollView {
                if days.isEmpty {
                    empty
                        .padding(.horizontal, HomeMetrics.contentInset).padding(.top, 96)
                } else {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        privacyLine
                        ForEach(Array(days.enumerated()), id: \.element.id) { d, day in
                            Section {
                                // Pictures do not scale; tile titles scale up to AX1 and wrap to two lines from xxxLarge (beyond AX1
                                // they broke words mid-way). Only the tiles are capped: day headers and the empty state scale fully.
                                MomentsDay(day: day, dayIndex: d, width: width > 0 ? width : 428, revealBase: revealBase(d),
                                           seen: seen, menuFor: $menuFor, session: session)
                                    .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                            } header: {
                                header(day, index: d)
                            }
                        }
                    }
                    .padding(.horizontal, HomeMetrics.contentInset).padding(.top, 8).padding(.bottom, 48)
                }
            }
            .scrollIndicators(.hidden)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        }
        .onChange(of: scenePhase) { _, p in if p == .active { seen.activated { CardStores.shared.current?.days.flatMap(\.cards) ?? [] } } }
        .onChange(of: paintingKey, initial: true) { _, _ in seen.observe(days.flatMap(\.cards)) }
        // The one-time privacy line leaves once the owner moves on from Moments after a card is ready (the shelf's rule, doc 31 1.6.1).
        .onDisappear { privacyNoteSeen() }
        .onChange(of: session.menu.tab) { _, t in if t != .memory { privacyNoteSeen() } }
        #if DEBUG
        .task(id: session.entries.count) { (store as? FixtureCardStore)?.bind(session) }
        #endif
    }

    private var paintingKey: [String] { days.flatMap(\.cards).filter { $0.state == .painting }.map(\.id) }

    // MARK: Today's shelf (ia-spec 3.7)
    //
    // The shelf of Home moves here. Moments already opens on Today's cards, newest first, so the shelf adds no second row of the same
    // pictures (`CardShelf` itself needs the Home Stage's geometry and hides off Home); it brings its one-time privacy line.

    @ViewBuilder private var privacyLine: some View {
        if store?.needsPrivacyNote == true {
            HiText(V4.home("card.privacy.once"), .caption, ink: .muted)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.bottom, 24)
                .accessibilityIdentifier("moments.privacy")
        }
    }

    private func privacyNoteSeen() {
        guard let s = store, s.needsPrivacyNote, s.today.contains(where: { $0.state == .ready }) else { return }
        s.privacyNoteShown()
    }

    /// Tile order of the first tile of day `d` (Texts reveal: first 12 tiles only).
    private func revealBase(_ d: Int) -> Int { days.prefix(d).reduce(0) { $0 + $1.cards.count } }

    // MARK: Header

    private func header(_ day: CardDay, index: Int) -> some View {
        Text(Self.dayTitle(day.date))
            .hiType(.caption, strong: true)
            .foregroundStyle(Color.sh.mutedForeground)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, index == 0 ? 0 : 32)
            .padding(.bottom, 12)
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier("moments.day.\(index)")
    }

    static func dayTitle(_ date: Date, now: Date = Date()) -> String {
        let cal = Calendar.current
        if cal.isDate(date, inSameDayAs: now) { return V4.home("moments.today") }
        if let y = cal.date(byAdding: .day, value: -1, to: now), cal.isDate(date, inSameDayAs: y) { return V4.home("moments.yesterday") }
        return date.formatted(.dateTime.weekday(.wide).day().month(.abbreviated).locale(.hi))
    }

    // MARK: Empty (1.7 table)

    private var empty: some View {
        let a = store?.availability
        let off = a == .off
        let reason: String? = switch a {
        case .needsCloud?, .noKey?, .keyRejected?: CardActions.reason(a!)
        default: nil
        }
        let description = off ? V4.home("card.unavail.off") : (reason ?? V4.home("moments.empty.d"))
        return ShEmpty {
            ShEmptyHeader {
                ShEmptyMedia(.icon(.image))
                ShEmptyTitle(V4.home("moments.empty.title"))
                ShEmptyDescription(description)
            }
            if off || reason != nil {
                ShEmptyContent {
                    ShButton(V4.home("moments.off.open"), variant: .outline, size: .sm) { session.menu.open(.settings, reduceMotion: reduce) }
                        .accessibilityIdentifier("moments.settings")
                }
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityIdentifier("moments.empty")
    }
}

/// Grid numbers (1.7): 3 columns, gap 12, cell `s = floor((W - 48 - 24) / 3)`, large `L = 2s + 12`, title block `t = lines x titleLine`.
nonisolated struct MomentsMetrics: Equatable {
    var width: CGFloat
    var titleLine: CGFloat
    var lines: Int

    static let gap: CGFloat = 12
    /// `W` is the page width; the page gutter is 24 each side.
    var s: CGFloat { floor((width - 2 * HomeMetrics.contentInset - 2 * Self.gap) / 3) }
    var large: CGFloat { 2 * s + Self.gap }
    var t: CGFloat { CGFloat(lines) * titleLine }
    /// Block A = max(L + 6 + t, 2 (s + 6 + t) + 12); the large tile is top-aligned and the leftover is paper.
    var blockA: CGFloat { max(large + HomeMetrics.cardTitleGap + t, 2 * (s + HomeMetrics.cardTitleGap + t) + Self.gap) }

    /// Titles wrap to two lines from xxxLarge.
    static func lines(for dts: DynamicTypeSize) -> Int { dts >= .xxxLarge ? 2 : 1 }
}

/// One day: Block A (large + side column of two, mirrored on odd days), then Row B (cards 4-6, leading-aligned).
/// Its metrics are read under the tiles' own (capped) Dynamic Type size, so the title block matches the titles drawn.
private struct MomentsDay: View {
    let day: CardDay
    let dayIndex: Int
    let width: CGFloat
    let revealBase: Int
    let seen: CardSeen
    @Binding var menuFor: String?
    let session: NoteSession

    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.dynamicTypeSize) private var dts
    @Environment(\.locale) private var locale
    /// One `caption` line box (18 Latin / 20 CJK, doc 35), scaled with the text size.
    private var titleLine: CGFloat { HiFont.lineBox(.caption, script: .of(locale), size: dts) }

    private var metrics: MomentsMetrics { MomentsMetrics(width: width, titleLine: titleLine, lines: MomentsMetrics.lines(for: dts)) }

    var body: some View {
        let cards = day.cards
        let side = Array(cards.dropFirst().prefix(2))
        let rowB = Array(cards.dropFirst(3).prefix(3))
        VStack(alignment: .leading, spacing: MomentsMetrics.gap) {
            HStack(alignment: .top, spacing: MomentsMetrics.gap) {
                if dayIndex.isMultiple(of: 2) {
                    largeTile(cards[0])
                    sideColumn(side)
                } else {
                    sideColumn(side)
                    largeTile(cards[0])
                }
            }
            .frame(height: metrics.blockA, alignment: .top)
            .frame(maxWidth: .infinity, alignment: .leading)
            if !rowB.isEmpty {
                HStack(alignment: .top, spacing: MomentsMetrics.gap) {
                    ForEach(Array(rowB.enumerated()), id: \.element.id) { j, c in tile(c, index: 3 + j, side: metrics.s, radius: ShRadius.xl) }
                }
            }
        }
        #if DEBUG
        .overlay(alignment: .topLeading) { if dayIndex == 0 { probe } }
        #endif
    }

    #if DEBUG
    /// UI tests read the grid numbers of the first day from here.
    private var probe: some View {
        Color.clear.frame(width: 1, height: 1)
            .accessibilityElement(children: .ignore)
            .accessibilityIdentifier("moments.probe")
            .accessibilityValue("lines=\(metrics.lines) s=\(Int(metrics.s)) L=\(Int(metrics.large)) blockA=\(Int(metrics.blockA.rounded()))")
            .allowsHitTesting(false)
    }
    #endif

    /// With one card there is no side column (the large tile alone); its slot keeps the rhythm only when cards exist.
    @ViewBuilder private func sideColumn(_ cards: [HiCard]) -> some View {
        if !cards.isEmpty {
            VStack(alignment: .leading, spacing: MomentsMetrics.gap) {
                ForEach(Array(cards.enumerated()), id: \.element.id) { j, c in tile(c, index: 1 + j, side: metrics.s, radius: ShRadius.xl) }
            }
            .frame(width: metrics.s, alignment: .topLeading)
        }
    }

    private func largeTile(_ c: HiCard) -> some View {
        tile(c, index: 0, side: metrics.large, radius: ShRadius.xl2)
    }

    private func tile(_ c: HiCard, index i: Int, side: CGFloat, radius: CGFloat) -> some View {
        CardTile(card: c, side: side, radius: radius, titleLine: metrics.titleLine, showsTitles: true, titleLines: metrics.lines,
                 reveals: seen.contains(c.id), animates: true,
                 identifier: "moments.card.\(dayIndex).\(i)",
                 menuOpen: Binding(get: { menuFor == c.id }, set: { menuFor = $0 ? c.id : (menuFor == c.id ? nil : menuFor) }),
                 onTap: { CardActions.tap(c, session: session, fromMoments: true, reduceMotion: reduce) },
                 onRemove: { CardActions.remove(c, session: session) })
            .overlay(alignment: .topTrailing) {
                // The long-press menu is also one tap away (ia-spec 3.7: no gesture is the only way to an action).
                ShButton(icon: .ellipsis, variant: .secondary, size: .iconSm, shape: .pill) { menuFor = c.id }
                    .accessibilityLabel(V4.shell("nav.more"))
                    .accessibilityIdentifier("moments.more.\(dayIndex).\(i)")
            }
            .modifier(MomentsReveal(order: revealBase + i))
    }
}

/// Moments first open (1.4): 18 Texts reveal per tile, stagger 40 ms, first 12 tiles only; once per launch. Reduce Motion: opacity.
private struct MomentsReveal: ViewModifier {
    let order: Int
    @MainActor static var done = false
    @Environment(\.accessibilityReduceMotion) private var reduce
    @State private var shown = MomentsReveal.done

    func body(content: Content) -> some View {
        content
            .opacity(shown || order >= 12 ? 1 : 0)
            .blur(radius: shown || order >= 12 || reduce ? 0 : Motion.td.blur3)
            .offset(y: shown || order >= 12 || reduce ? 0 : Motion.td.d12)
            .onAppear {
                guard !shown, order < 12 else { return }
                let a = reduce ? Motion.td.easeInOut(Motion.td.quick) : Motion.td.smoothOut(Motion.td.verySlow)
                withAnimation(a.delay(Double(order) * Motion.td.stagger)) { shown = true }
                Task { @MainActor in try? await Task.sleep(for: .seconds(1)); MomentsReveal.done = true }
            }
    }
}
