import HiCore
import HiDesign
import SwiftUI

/// Moments (doc 31, 1.7): "your own Discover". Every day with cards, newest first, one `LazyVStack` section per day (headers not pinned).
/// A day is a small/large rhythm of squares: Block A = one large tile and a column of two small ones (mirrored on odd days),
/// Row B = up to three small tiles. Tap and long-press as on Home (a tap first returns Home). Availability shows only in the empty state.
struct MomentsPage: View {
    let session: NoteSession

    var body: some View {
        let _ = LanguageModel.shared.current
        PageScaffold(session: session, title: V4.menu("moments")) {
            // Pictures do not scale; titles scale up to AX1 and wrap to two lines from xxxLarge (larger sizes broke words mid-way).
            MomentsContent(session: session).dynamicTypeSize(...DynamicTypeSize.accessibility1)
        }
    }
}

/// The scrolling days (or the empty state), under the page header.
private struct MomentsContent: View {
    let session: NoteSession

    @Environment(\.dynamicTypeSize) private var dts
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduce
    @ScaledMetric(relativeTo: .footnote) private var titleLine = HomeMetrics.cardTitleHeight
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
                        ForEach(Array(days.enumerated()), id: \.element.id) { d, day in
                            Section {
                                MomentsDay(day: day, dayIndex: d, metrics: metrics, revealBase: revealBase(d),
                                           seen: seen, menuFor: $menuFor, session: session)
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
        #if DEBUG
        .task(id: session.entries.count) { (store as? FixtureCardStore)?.bind(session) }
        #endif
    }

    private var paintingKey: [String] { days.flatMap(\.cards).filter { $0.state == .painting }.map(\.id) }

    var metrics: MomentsMetrics {
        MomentsMetrics(width: width > 0 ? width : 428, titleLine: titleLine, lines: dts >= .xxxLarge ? 2 : 1)
    }

    /// Tile order of the first tile of day `d` (Texts reveal: first 12 tiles only).
    private func revealBase(_ d: Int) -> Int { days.prefix(d).reduce(0) { $0 + $1.cards.count } }

    // MARK: Header

    private func header(_ day: CardDay, index: Int) -> some View {
        Text(Self.dayTitle(day.date))
            .font(.sh(.xs, .medium))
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
                    ShButton(V4.home("moments.off.open"), variant: .outline, size: .sm) { session.menu.select(.settings, reduceMotion: reduce) }
                        .accessibilityIdentifier("moments.settings")
                }
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityIdentifier("moments.empty")
    }
}

/// Grid numbers (1.7): 3 columns, gap 12, cell `s = floor((W - 48 - 24) / 3)`, large `L = 2s + 12`, title block `t = lines x titleLine`.
struct MomentsMetrics: Equatable {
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
}

/// One day: Block A (large + side column of two, mirrored on odd days), then Row B (cards 4-6, leading-aligned).
private struct MomentsDay: View {
    let day: CardDay
    let dayIndex: Int
    let metrics: MomentsMetrics
    let revealBase: Int
    let seen: CardSeen
    @Binding var menuFor: String?
    let session: NoteSession

    @Environment(\.accessibilityReduceMotion) private var reduce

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
    }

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
                 reveals: seen.contains(c.id), animates: session.menu.progress == 0,
                 identifier: "moments.card.\(dayIndex).\(i)",
                 menuOpen: Binding(get: { menuFor == c.id }, set: { menuFor = $0 ? c.id : (menuFor == c.id ? nil : menuFor) }),
                 onTap: { CardActions.tap(c, session: session, fromMoments: true, reduceMotion: reduce) },
                 onRemove: { CardActions.remove(c, session: session) })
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
