import AVFoundation
import HiCore
import HiDesign
import HiIntent
import SwiftUI
import UIKit

// MARK: - 顶部渐隐

/// Stage 内容比区域高时，顶部 24 pt 渐隐（规格 2.4）。
struct HiTopFade: ViewModifier {
    var active: Bool
    func body(content: Content) -> some View {
        content.mask {
            VStack(spacing: 0) {
                LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: active ? HomeMetrics.topFade : 0)
                Color.black   // lint-ui:allow
            }
        }
    }
}

// MARK: - Stage 区

/// 底部锚定的滚动区：现在（Stage 上唯一的占用者）贴底，至少占满整个区域，所以静止时 Home 只显示现在。
/// Round 6 (owner item 5): above the present lies the past. Scrolling up shows the history (`HomeHistory`), day by day with sticky date
/// chips, loaded a page at a time as it nears the top. The scroll view stays anchored to the bottom, so an older page arriving above,
/// or a row measuring taller than estimated, never moves what is on screen.
struct StageZone: View {
    let session: NoteSession
    let driver: StageDriver
    let history: HomeHistory
    /// 输入中：问候淡出，答案压到 40 %（规格 5.1）。
    let typing: Bool
    /// 答案压暗（规格 5.1）只在草稿里已有字时；只是键盘起来（对话继续）时答案保持原样，用户要边读边写。
    var dimsAnswer: Bool? = nil

    /// The present block's height (the occupant, at least the zone's height).
    @State private var presentHeight: CGFloat = 0
    /// The occupant's own frame (global), before it is stretched to the zone, with the identity it was measured for: what the card
    /// shelf's fit rule measures (doc 31, 1.1). Right after the occupant changes the key is still the old one until the new content is laid out.
    @State private var occupantFrame = OccupantFrame()
    /// The Stage zone's frame (global).
    @State private var zoneFrame: CGRect = .zero
    /// Where the scroll is, in a few coarse facts (they change rarely, so scrolling does not re-render the Stage every frame).
    @State private var spot = ScrollSpot()
    /// The last scroll geometry (a box, so writing it does not re-render).
    @State private var lastGeometry = GeometryBox()
    @State private var scrollPhase: ScrollPhase = .idle
    /// The Stage keeps to the bottom (the present) until the owner scrolls; back at rest at the bottom it keeps to it again.
    /// Lazy history rows above are measured late (much taller at large Dynamic Type), which moved the present off screen.
    @State private var followsBottom = true
    /// The content offset where the owner's drag began (keyboard dismissal by dragging down).
    @State private var dragStart: CGFloat?
    @State private var position = ScrollPosition(edge: .bottom)
    /// The swipe down that folds a large result (follows the finger, resets on its own when the gesture ends or is cancelled).
    @GestureState private var swipe: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.scenePhase) private var scenePhase

    private var stage: StageState { session.stage }
    static let presentID = "stage.present"

    private var identity: String {
        switch stage.occupant {
        case .none: "none"
        case .greeting: "greeting"
        case .notice(let n): "notice:\(n.kind.rawValue)"
        case .answer(let a): "answer:" + (a.entryID ?? "")
        case .approval(let a): "approval:" + a.id
        case .recording: "recording"
        case .run(let r): "run:" + r.id
        }
    }

    var body: some View {
        GeometryReader { g in
            let zone = g.size.height
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                    HistorySections(session: session, history: history)
                    present(zone: zone)
                        .id(Self.presentID)
                }
            }
            .scrollPosition($position)
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .defaultScrollAnchor(.bottom)
            // Rows measured late (lazy) or a page arriving above change the content size: keep the bottom where it is, so the present
            // stays at rest and a reader of the history keeps their place.
            .defaultScrollAnchor(.bottom, for: .sizeChanges)
            .scrollBounceBehavior(.basedOnSize)
            // A large result that fits the Stage folds with a swipe down (round 6, item 4): the drag is the fold's, not the scroll's,
            // until it is folded; the next swipe scrolls into the history.
            .scrollDisabled(swipeFolds(zone: zone))
            // The spot depends on the scroll geometry AND the present block's height, which is measured in the same layout pass in
            // no fixed order: keep the last geometry (unobserved, so scrolling does not re-render) and recompute on either change.
            // Before, a geometry change seen before the first height measure (present = 0) read as "history in view" until the next
            // scroll, which hid the card shelf and the top fade.
            .onScrollGeometryChange(for: ScrollGeometry.self) { $0 } action: { _, g in
                lastGeometry.value = g
                respot(zone: zone)
            }
            .onChange(of: presentHeight) { respot(zone: zone) }
            .onChange(of: zone) { respot(zone: zone) }
            .onScrollGeometryChange(for: Bool.self) { geo in
                guard let start = dragStart else { return false }
                return start - geo.contentOffset.y > 24
            } action: { _, pulled in
                // Dragging down while writing puts the keyboard away (spec 10 item 1), now that the Stage scrolls (it has a past).
                if pulled, session.isComposerFocused { session.dismissKeyboard() }
            }
            .onScrollPhaseChange { _, p, ctx in phaseChanged(p, offset: ctx.geometry.contentOffset.y) }
            .modifier(HiTopFade(active: presentHeight > zone + 1 && !spot.historyInView))
            .motion(Motion.td.smoothOut(Motion.td.verySlow), value: identity)
            // Today's cards rest on the paper above the Stage content; the content stays bottom-anchored and does not move (doc 31, 1.1).
            // Not over the history: they belong to the present.
            .overlay(alignment: .topLeading) { CardShelf(session: session, zone: zoneFrame, content: occupantFrame, away: spot.historyInView) }
            .overlay(alignment: .bottomTrailing) { backToNow }
            #if DEBUG
            .overlay(alignment: .topTrailing) { probe }
            #endif
            .onChange(of: history.revision) { _, _ in if spot.nearTop { history.loadEarlier() } }
        }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { zoneFrame = $0 }
        .onChange(of: stage.presentIDs, initial: true) { _, ids in history.setPresent(ids) }
        .onChange(of: stage.foldableID, initial: true) { _, id in if id != nil { noteShown() } }
        .onChange(of: identity) { _, _ in toPresent(animated: true) }
        .onChange(of: session.scrollRequest?.token) { _, _ in if session.scrollRequest?.id == "bottom" { toPresent(animated: true) } }
        .onChange(of: stage.drawers.isEmpty) { _, empty in if empty { settle() } }
        .onChange(of: scenePhase) { _, p in
            switch p {
            case .background: stage.foldSignal(.backgrounded(Date()))
            case .active:
                stage.foldSignal(.foregrounded)
                noteShown()
            default: break
            }
        }
    }

    // MARK: The present

    private func present(zone: CGFloat) -> some View {
        // Hi's mark (doc 32, motion c) sits above whatever Hi is saying. It is outside the occupant's identity, so it never takes
        // part in the occupant swap (no blur, no offset on the brand): it only moves with the layout and fades as a container.
        // While your own voice (recording) or a decision (approval) holds the Stage the mark is not in the layout at all: an
        // invisible 44 pt block there pushed an approval into scrolling and hid the cards sooner (round 5 review).
        VStack(alignment: .leading, spacing: HiStageMark.gap) {
            if markOccupies { HiStageMark(shown: markShown).transition(.opacity) }
            occupantView
                .id(identity)
                .transition(reduce ? .opacity : .blurFade(blur: Motion.td.blur3, dy: Motion.td.d12))
        }
            .padding(.horizontal, HomeMetrics.contentInset)
            .offset(y: swipe)
            .onGeometryChange(for: OccupantFrame.self) { [key = stage.occupant.identityKey] in OccupantFrame(key: key, rect: $0.frame(in: .global)) } action: { occupantFrame = $0 }
            .frame(maxWidth: .infinity, minHeight: zone, alignment: .bottomLeading)
            .keyboardDismissArea(session: session)
            // The blank part of the Stage takes the fold swipe too: a result set at a smaller role leaves more of it empty, and a swipe
            // that starts there used to fall through to the (disabled) scroll and do nothing.
            .contentShape(Rectangle())
            .gesture(foldSwipe, including: swipeFolds(zone: zone) ? .all : .subviews)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { presentHeight = $0 }
            .motion(Motion.td.layout, value: stage.isFolded(stage.foldableID))
    }

    /// The mark takes layout space (and counts for the card shelf's fit rule, doc 31 1.1, which keeps clear space above it) only where
    /// it can show: not over a recording or an approval.
    private var markOccupies: Bool {
        switch stage.occupant {
        case .recording, .approval: return false
        default: return true
        }
    }

    /// The mark shows while Hi is the one speaking on the Stage (greeting, empty Home, an answer from thinking to done, a notice, a run).
    /// Not over your own voice (recording) or a decision (approval); it steps back as soon as you write (the greeting fades on focus,
    /// everything else on the first character), so there is one thing at a time.
    private var markShown: Bool {
        switch stage.occupant {
        case .recording, .approval: return false
        case .none, .greeting: return !typing
        default: return !(dimsAnswer ?? typing)
        }
    }

    @ViewBuilder private var occupantView: some View {
        switch stage.occupant {
        case .none:
            Color.clear.frame(height: 0)
        case .greeting(let g):
            GreetingStage(sentence: g, showsIntentLine: !session.hasSentBefore).opacity(typing ? 0 : 1)
                .motion(typing ? Motion.td.easeInOut(Motion.td.quick) : Motion.td.easeInOut(Motion.td.quick).delay(HomeMetrics.keyboardSettle), value: typing)
        case .notice(let n) where n.kind == .question:
            QuestionStage(driver: driver, notice: n)
        case .notice(let n):
            NoticeStage(session: session, driver: driver, notice: n)
        case .answer(let a):
            AnswerStage(session: session, answer: a, size: stage.scaleSize, onStage: true)
                .opacity(dimsAnswer ?? typing ? 0.4 : 1).motion(Motion.td.easeInOut(Motion.td.quick), value: dimsAnswer ?? typing)
        case .approval(let a):
            ApprovalStage(session: session, driver: driver, approval: a, size: stage.scaleSize)
        case .recording(let r):
            RecordingStage(session: session, recording: r, size: stage.scaleSize)
        case .run(let r):
            RunStage(session: session, run: r, size: stage.scaleSize)
        }
    }

    // MARK: Back to now

    @ViewBuilder private var backToNow: some View {
        if spot.farAway {
            ShButton(icon: .arrowDown, variant: .outline, size: .iconSm) { HiHaptics.selection(); toPresent(animated: true) }
                .accessibilityLabel(V4.home("history.now"))
                .accessibilityIdentifier("history.now")
                .padding(.trailing, HomeMetrics.contentInset - 6)
                .padding(.bottom, 4)
                .transition(.opacity)
        }
    }

    private func toPresent(animated: Bool) {
        guard !spot.atBottom else { return }
        if animated, !reduce { withAnimation(Motion.td.layout) { position.scrollTo(edge: .bottom) } } else { position.scrollTo(edge: .bottom) }
    }

    // MARK: Scrolling -> history paging, fold rules

    /// Recomputes the spot from the last geometry and the present block's current height; acts only when a fact flips.
    /// Until the present block has been measured there is no history to be in view.
    private func respot(zone: CGFloat) {
        guard let g = lastGeometry.value, presentHeight > 0 else { return }
        let s = ScrollSpot(g, present: presentHeight, zone: zone)
        if followsBottom, !s.atBottom, scrollPhase == .idle {
            position.scrollTo(edge: .bottom)
            return
        }
        guard s != spot else { return }
        let was = spot
        spot = s
        scrolled(from: was, to: s, zone: zone)
    }

    private func scrolled(from was: ScrollSpot, to s: ScrollSpot, zone: CGFloat) {
        if s.nearTop, !was.nearTop || s.contentGrew(from: was) { history.loadEarlier() }
        // Read: the owner scrolled up past the result into the history.
        if s.awayFromPresent, !was.awayFromPresent { stage.foldSignal(.scrolledAway(fits: presentHeight <= zone + 1)) }
        if s.atBottom, !was.atBottom, scrollPhase == .idle { settle() }
    }

    private func phaseChanged(_ p: ScrollPhase, offset: CGFloat) {
        scrollPhase = p
        #if DEBUG
        FrameMeter.shared.start()
        FrameMeter.shared.scrolling = p != .idle
        #endif
        switch p {
        case .interacting:
            followsBottom = false
            if dragStart == nil { dragStart = offset }
        case .idle:
            dragStart = nil
            if spot.atBottom { followsBottom = true; settle() }
        default: break
        }
    }

    /// The Stage is fully in view again (at rest at the bottom, no drawer over it): a result that was read folds now.
    private func settle() {
        guard spot.atBottom, stage.drawers.isEmpty else { return }
        noteShown()
        withAnimation(reduce ? nil : Motion.td.layout) { stage.foldSignal(.atRest) }
    }

    /// A large result is on screen while Hi is active.
    private func noteShown() {
        guard scenePhase == .active, !spot.historyInView, stage.foldableID != nil else { return }
        stage.foldSignal(.shown(Date()))
    }

    #if DEBUG
    /// top/visible/content/insets/present of the last scroll geometry, for failures that say "history in view".
    private var geometryNote: String {
        guard let g = lastGeometry.value else { return "-" }
        let n = { (v: CGFloat) in String(Int(v.rounded())) }
        return [n(g.contentOffset.y), n(g.containerSize.height), n(g.contentSize.height), n(g.contentInsets.top), n(g.contentInsets.bottom),
                n(presentHeight)].joined(separator: "/")
    }

    /// UI tests read the history and fold state from here.
    private var probe: some View {
        let fid = stage.foldableID
        let value = [
            "items=\(history.itemCount)", "days=\(history.days.count)", "more=\(history.hasMore ? 1 : 0)",
            "inView=\(spot.historyInView ? 1 : 0)", "bottom=\(spot.atBottom ? 1 : 0)",
            "foldable=\(fid ?? "-")", "folded=\(stage.isFolded(fid) ? 1 : 0)", "pending=\(fid.flatMap { stage.folds[$0]?.pending } == true ? 1 : 0)",
            "oldest=\(history.days.first?.id ?? "-")", "phase=\(scrollPhase == .idle ? "idle" : "moving")",
            "geo=" + geometryNote,
        ].joined(separator: " ") + (FrameMeter.enabled ? " " + FrameMeter.shared.summary : "")
        return Color.clear.frame(width: 1, height: 1)
            .accessibilityElement(children: .ignore)
            .accessibilityIdentifier("home.history.probe")
            .accessibilityValue(value)
            .allowsHitTesting(false)
    }
    #endif

    // MARK: Swipe down folds

    private func swipeFolds(zone: CGFloat) -> Bool {
        guard let id = stage.foldableID, !stage.isFolded(id), !session.isComposerFocused, spot.atBottom else { return false }
        return presentHeight <= zone + 1
    }

    private var foldSwipe: some Gesture {
        DragGesture(minimumDistance: 12)
            .updating($swipe) { v, state, _ in
                let dy = v.translation.height
                guard dy > 0, dy > abs(v.translation.width) else { state = 0; return }
                state = dy < 80 ? dy * 0.6 : 48 + (dy - 80) * 0.15          // follows, then resists
            }
            .onEnded { v in
                let dy = v.translation.height
                guard dy > abs(v.translation.width), dy > 56 || v.predictedEndTranslation.height > 160 else { return }
                HiHaptics.selection()
                withAnimation(reduce ? nil : Motion.td.layout) { stage.foldSignal(.fold) }
            }
    }
}

/// Holds the last `ScrollGeometry` outside SwiftUI's observation.
final class GeometryBox {
    var value: ScrollGeometry?
}

/// Where the Stage's scroll is, as the few facts Home acts on. Equatable and coarse: scrolling only re-renders when one of them flips.
nonisolated struct ScrollSpot: Equatable, Sendable {
    /// History is in view (the viewport's top is above the present block).
    var historyInView = false
    /// Scrolled up past the present far enough to count as reading the history (a third of the Stage).
    var awayFromPresent = false
    /// At rest position: the bottom edge (within `slack`).
    var atBottom = true
    /// More than half a Stage away from the bottom: the "back to now" control shows.
    var farAway = false
    /// Close to the top of what is loaded: time for the next older page.
    var nearTop = false
    /// Content height in 256 pt steps (a page arriving above bumps it).
    var contentStep = 0

    /// Points of drift that still count as "at rest at the bottom" (lazy rows settle by a point or two; seen 2 pt on the simulator).
    static let slack: CGFloat = 6

    init() {}

    init(_ g: ScrollGeometry, present: CGFloat, zone: CGFloat) {
        let top = g.contentOffset.y + g.contentInsets.top
        let visible = g.containerSize.height - g.contentInsets.top - g.contentInsets.bottom
        let fromBottom = g.contentSize.height - (top + visible)
        let reveal = (g.contentSize.height - present) - top
        historyInView = reveal > Self.slack
        awayFromPresent = reveal > max(80, zone / 3)
        atBottom = fromBottom < Self.slack
        farAway = fromBottom > max(200, zone / 2)
        nearTop = top < max(800, visible * 2)
        contentStep = Int(g.contentSize.height / 256)
    }

    func contentGrew(from was: ScrollSpot) -> Bool { contentStep != was.contentStep }
}

// MARK: - 问候

struct GreetingStage: View {
    let sentence: V4Sentence
    /// 第一次发送之前的空 Home 上，那一句说 Hi 会做什么（意图规格 9）；发送过一次就不再出现。
    var showsIntentLine = true
    var body: some View {
        let _ = LanguageModel.shared.current
        HiTextStack(.display, above: .caption) {
            HiText(V4.render(sentence), .display).stageBlock()
            if sentence.key == "first.hi", showsIntentLine { HiText(V4.home("first.intent"), .caption) }
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - 录音

struct RecordingStage: View {
    let session: NoteSession
    let recording: StageRecording
    let size: StageRole
    @Environment(\.accessibilityReduceMotion) private var reduce
    /// Round 7: "Understanding" shows 150 ms after the words froze, so a router that answers at once never flashes it.
    @State private var understandingShown = false

    private var understanding: Bool { recording.phase == .understanding }

    /// One short line per state (round 7): listening / listening until you stop / understanding.
    private var line: String {
        if recording.isShowAndTell { return V4.home("watching") }
        if understanding { return understandingShown ? V4.home("voice.understanding") : V4.home("listening") }
        return V4.home(recording.ending == .kept ? "voice.kept" : "listening")
    }

    var body: some View {
        let _ = LanguageModel.shared.current
        let live = session.capture != .idle && !understanding
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 8) {
                // The red dot means "listening to you"; it leaves the moment the recording does (no red while understanding).
                ShDot(size: 8, pulsing: live, tone: .recording)
                    .opacity(understanding ? 0 : 1)
                    .accessibilityHidden(true)
                ZStack(alignment: .leading) {
                    HiText(line, .caption).id(line).transition(.opacity)       // 计时只在输入区里出现（一个计时器）
                }
                .motion(Motion.td.easeInOut(Motion.td.quick), value: line)
            }
            if !recording.isShowAndTell { transcript }
            if recording.ending == .auto, !understanding, !recording.isShowAndTell { keepListening.transition(.opacity) }
        }
        .motion(Motion.td.easeInOut(Motion.td.quick), value: recording.ending)
        .motion(Motion.td.easeInOut(Motion.td.quick), value: understanding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .task(id: understanding) {
            guard understanding else { understandingShown = false; return }
            #if DEBUG
            if DebugScenes.pauseFraction("understanding") != nil { understandingShown = true; return }
            #endif
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled else { return }
            understandingShown = true
            session.stage.understandingShownCount += 1
            AccessibilityNotification.Announcement(V4.home("voice.understanding")).post()
        }
    }

    /// 已确认的字 foreground；最后还没定的一段 muted（Shimmer 的静态版）。大小只降不升。
    /// Round 7: understanding = the frozen words in muted ink with a highlight sweeping through them (2 s, linear, looping), as if
    /// Hi were reading them. Reduce Motion: the muted words, still.
    @ViewBuilder private var transcript: some View {
        if !(recording.transcript + recording.pendingTail).isEmpty {
            if understanding, understandingShown {
                ZStack(alignment: .topLeading) {
                    words(Text(recording.transcript + recording.pendingTail).foregroundStyle(Color.sh.mutedForeground))
                    if !reduce { ReadingSweep { words(Text(recording.transcript + recording.pendingTail).foregroundStyle(Color.sh.foreground)) } }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(recording.transcript + recording.pendingTail)
            } else {
                words(Text(recording.transcript).foregroundStyle(Color.sh.foreground) + Text(recording.pendingTail).foregroundStyle(Color.sh.mutedForeground))
            }
        }
    }

    private func words(_ t: Text) -> some View {
        t.hiType(HiType(size), script: .of(recording.transcript + recording.pendingTail))
            .fixedSize(horizontal: false, vertical: true)
            .stageBlock()
    }

    /// Round 7: one quiet word under the live words. Tapped: this recording no longer ends when you pause; Stop ends it.
    private var keepListening: some View {
        Button { session.micKeepListening() } label: {
            Text(V4.home("voice.keep"))
                .hiType(.caption, strong: true)
                .foregroundStyle(Color.sh.mutedForeground)
                .frame(minHeight: 44, alignment: .leading)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("voice.keep")
        .accessibilityHint(V4.home("voice.keep.hint"))
    }
}

/// Round 7, understanding: `content` (the same words in foreground ink) shown only through a soft band that moves left to right over
/// 2 s and loops (the Shimmer text of transitions.dev, `ShimmerSweep`, over a block of any height).
private struct ReadingSweep<Content: View>: View {
    @ViewBuilder let content: () -> Content
    var body: some View {
        TimelineView(.animation) { ctx in
            let t = ctx.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 2) / 2
            content()
                .mask {
                    GeometryReader { g in
                        LinearGradient(colors: [.clear, .black, .clear], startPoint: .leading, endPoint: .trailing)
                            .frame(width: g.size.width * 0.5)
                            .offset(x: -g.size.width * 0.5 + (g.size.width * 1.5) * t)
                    }
                }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// MARK: - 答案

struct AnswerStage: View {
    let session: NoteSession
    let answer: StageAnswer
    let size: StageRole
    /// On Home's Stage (folds, round 6); false inside a Peek, which always shows the whole answer.
    var onStage = false

    @State private var sources: AnswerSources?
    @Environment(\.accessibilityReduceMotion) private var reduce

    private var stage: StageState { session.stage }

    private var isThinking: (step: Int, notes: Int)? {
        if case .thinking(let s, let n) = answer.phase { return (s, n) }
        return nil
    }

    private var folded: Bool { onStage && stage.isFolded(answer.entryID) && (answer.phase == .done || answer.phase == .stopped) }

    var body: some View {
        let _ = LanguageModel.shared.current
        VStack(alignment: .leading, spacing: 0) {
            if let t = isThinking {
                ThinkingStatus(step: t.step, notes: t.notes)
            } else if folded {
                FoldedResult(icon: .quote, title: foldedTitle) { openFolded() }
            } else {
                let (markup, structured) = AnswerBody.markup(answer.text, citationCount: answer.citationIDs.count, streaming: answer.phase == .streaming)
                AnswerBody(text: answer.text, markup: markup, structured: structured, size: size, streaming: answer.phase == .streaming,
                           citationCount: answer.citationIDs.count, selected: stage.preview?.occurrence,
                           markerLabel: { markerLabel($0, markup) }, onMarker: { occ, display in openPreview(occ, display, markup) },
                           onCitation: { n in if let id = answer.entryID, n >= 1, n <= answer.citationIDs.count { stage.open(.source(askID: id, index: n - 1)) } })
                    .onLongPressGesture(minimumDuration: 0.4) { HiHaptics.impactLight(); stage.answerMenuOpen = true }
                    // 长按手势会吞掉下面「点空白收键盘」的按钮：点答案文字本身也收键盘（角标的点按照常先到角标）。
                    .keyboardDismissAlso(session: session)
                    .shDropdownMenu(isPresented: Bindable(stage).answerMenuOpen, anchor: .trigger) { answerMenu(markup) }
                if let cid = chatID, answer.phase == .done || answer.phase == .stopped, !answer.text.isEmpty {
                    chatFooter(cid)
                        .transition(reduce ? .opacity : .blurFade(blur: Motion.td.blur2, dy: Motion.td.d8))
                }
                if answer.phase == .done || answer.phase == .stopped, !answer.citationIDs.isEmpty, let sources, let snap = AskSnapshot.read(answer.entryID ?? "", session: session) {
                    SourcesBlock(session: session, snapshot: snap, sources: sources, isLocal: answer.isLocal || snap.model.isEmpty)
                        .transition(reduce ? .opacity : .blurFade(blur: Motion.td.blur2, dy: Motion.td.d8))
                }
                if onStage, let id = answer.entryID, stage.foldableID == id {
                    FoldButton { withAnimation(reduce ? nil : Motion.td.layout) { stage.foldSignal(.fold, id: id) } }
                        .padding(.leading, -12)
                        .padding(.top, 4)
                        .transition(.opacity)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .task(id: signature) { await loadSources() }
        .onChange(of: answer.phase) { _, p in
            if p == .done { AccessibilityNotification.Announcement(V4.home("a11y.answer.ready", answer.citationIDs.count)).post() }
        }
    }

    /// The folded row's title: the question (what the answer is about), else the answer's first line.
    private var foldedTitle: String {
        let q = answer.question.trimmingCharacters(in: .whitespacesAndNewlines)
        if !q.isEmpty { return q }
        return MarkdownPlain.line(answer.text.split(separator: "\n").first.map(String.init) ?? "")
    }

    /// Open: an ask's Peek; a chat answer (no stream entry) its own drawer.
    private func openFolded() {
        guard let id = answer.entryID else { return }
        HiHaptics.selection()
        stage.open(chatID != nil ? .record(id: id) : .peek(entryID: id))
    }

    /// 对话回答（`chat_…`）：不入库。回答下面一行安静的「Not saved · Keep」。
    private var chatID: String? { answer.entryID.flatMap { $0.hasPrefix(StageMapper.chatPrefix) ? $0 : nil } }

    @ViewBuilder private func chatFooter(_ id: String) -> some View {
        let kept = session.chat.turn(id)?.keptID != nil
        HStack(spacing: 4) {
            HiText(V4.home(kept ? "chat.saved" : "chat.notsaved"), .caption)
            if !kept {
                ShButton(V4.home("chat.keep"), variant: .ghost, size: .sm) { session.keepChat(id) }
                    .accessibilityIdentifier("chat.keep")
            }
        }
        .padding(.top, 8)
        .motion(Motion.td.easeInOut(Motion.td.quick), value: kept)
    }

    private var signature: String { "\(answer.entryID ?? ""):\(answer.phase == .done):\(answer.citationIDs.count):\(answer.text.count)" }

    @ViewBuilder private func answerMenu(_ markup: AnswerMarkup) -> some View {
        ShDropdownMenuItem(icon: .copy, title: V4.home("action.copy")) {
            UIPasteboard.general.string = markup.plain
            session.model.toaster.show(V4.home("toast.copied"))
        }
        ShDropdownMenuItem(icon: .share, title: V4.home("action.share")) { ShareSheet.present(markup.plain) }
        if let cid = chatID, session.chat.turn(cid)?.keptID == nil, answer.phase == .done {
            ShDropdownMenuItem(icon: .penLine, title: V4.home("chat.keep")) { session.keepChat(cid) }
        }
        if let id = answer.entryID, chatID == nil {
            ShDropdownMenuItem(icon: .refreshCw, title: V4.home("peek.askAgain")) { session.redoAsk(id) }
            ShDropdownMenuSeparator()
            ShDropdownMenuItem(icon: .trash, title: V4.home("action.forget"), role: .destructive) {
                session.delete(id)
                stage.currentAskID = nil
                session.model.toaster.show(V4.home("toast.forgot"), action: (V4.home("toast.undo"), { [weak session] in session?.undoDelete(id) }))
            }
        }
    }

    private func loadSources() async {
        guard answer.phase == .done || answer.phase == .stopped, let id = answer.entryID, let snap = AskSnapshot.read(id, session: session) else { sources = nil; return }
        sources = AnswerSources.make(snapshot: snap, text: answer.text, session: session)
        #if DEBUG
        if let d = DebugScenes.launch.drawer, d.kind == "marker", let n = Int(d.arg ?? ""), stage.preview == nil {
            try? await Task.sleep(for: .milliseconds(500))
            let markup = AnswerBody.markup(answer.text, citationCount: answer.citationIDs.count, streaming: false).0
            var occ = 0
            for t in markup.tokens { if case .marker(let disp, _) = t { if disp == n { openPreview(occ, disp, markup); break }; occ += 1 } }
        }
        #endif
    }

    private func markerLabel(_ display: Int, _ markup: AnswerMarkup) -> String {
        guard display - 1 < markup.sources.count, let id = answer.entryID, let snap = AskSnapshot.read(id, session: session) else { return "\(display)" }
        let c = snap.citations[markup.sources[display - 1]]
        return V4.home("cite.a11y", display, c.title, c.at?.formatted(.dateTime.day().month(.wide).locale(.hi)) ?? "")
    }

    private func openPreview(_ occurrence: Int, _ display: Int, _ markup: AnswerMarkup) {
        guard display - 1 < markup.sources.count, let id = answer.entryID, let snap = AskSnapshot.read(id, session: session) else { return }
        if stage.preview?.occurrence == occurrence { stage.preview = nil; return }
        let idx = markup.sources[display - 1]
        let query = AnswerSources.sentences(for: markup)[display].flatMap { $0.isEmpty ? nil : $0 } ?? markup.plain
        let info = CitationInfo.make(snap.citations[idx], query: query, session: session)
        HiHaptics.selection()
        withAnimation(reduce ? nil : Motion.td.smoothOut(Motion.td.quick)) {
            stage.preview = .init(occurrence: occurrence, display: display, info: info, askID: id, index: idx)
        }
    }
}

/// 思考中的一行状态（规格 S8）：Stage 字号、muted -> foreground 的 Shimmer；步骤由真实状态驱动，换行用 Text swap 04。
struct ThinkingStatus: View {
    let step: Int
    let notes: Int
    @Environment(\.accessibilityReduceMotion) private var reduce

    private var text: String {
        switch step {
        case 1: V4.home("thinking.1")
        case 2: V4.home("thinking.2", max(notes, 1))
        default: V4.home("thinking.3")
        }
    }

    var body: some View {
        let _ = LanguageModel.shared.current
        HiText(text, .title, ink: .muted).stageBlock()
            .overlay { if !reduce { ShimmerSweep(text: text) } }
            .id(step)
            .transition(reduce ? .opacity : .blurFade(blur: Motion.td.blur2, dy: Motion.td.d8))
            .motion(Motion.td.easeInOut(Motion.td.quick), value: step)
            .accessibilityLabel(text)
    }
}

/// Shimmer text 15：一道高光（foreground）从左扫过 muted 文字，2000 ms 线性循环。减弱动效：静态。
struct ShimmerSweep: View {
    let text: String
    var body: some View {
        TimelineView(.animation) { ctx in
            let t = ctx.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 2) / 2
            HiText(text, .title, ink: .primary).stageBlock()
                .mask {
                    GeometryReader { g in
                        LinearGradient(colors: [.clear, .black, .clear], startPoint: .leading, endPoint: .trailing)
                            .frame(width: g.size.width * 0.5)
                            .offset(x: -g.size.width * 0.5 + (g.size.width * 1.5) * t)
                    }
                }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// MARK: - 审批

struct ApprovalStage: View {
    let session: NoteSession
    let driver: StageDriver
    let approval: StageApproval
    let size: StageRole

    private var stage: StageState { session.stage }
    @Environment(\.accessibilityReduceMotion) private var reduce

    /// 用户回了一句话（"可以" / "不要"）：affirm 头只给出倾向，这里只是把对应的按钮做成主按钮；批不批准仍要点。
    private var preselected: AffirmLabel? {
        guard let p = stage.approvalPreselect, p.id == approval.id else { return nil }
        return p.choice
    }

    /// 用户对这个审批说的那句话（发送 reply 之后）。
    private var said: String? {
        guard let p = stage.approvalPreselect, p.id == approval.id, !p.said.isEmpty else { return nil }
        return p.said.count > 40 ? String(p.said.prefix(39)) + "…" : p.said
    }

    private var info: (trust: Int, line: String?) {
        let rec = ((try? session.store.vault.approval(id: approval.id)) ?? nil)
        let payload = rec.map { ApprovalPayloadInfo.decode($0.payload) }
        let trust = rec.flatMap { r in ((try? session.store.vault.task(id: r.taskID)) ?? nil)?.trust } ?? 1
        let parts = [payload?.detail, payload?.reason].compactMap { $0 }.filter { !$0.isEmpty }
        return (trust, parts.first)
    }

    var body: some View {
        let _ = LanguageModel.shared.current
        let meta = info
        let lingering = stage.approvedLinger == approval.id
        VStack(alignment: .leading, spacing: 16) {
            HiText(MarkdownPlain.line(approval.sentence), HiType(size)).stageBlock()
            HStack(spacing: 8) {
                ShBadge("T\(meta.trust)", variant: .outline)
                if approval.count > 1 {
                    HiText(V4.home("approval.of", approval.position, approval.count), .caption).contentTransition(.numericText())
                        .motion(Motion.td.smoothOut(0.455), value: approval.position)
                    if meta.line != nil { HiText("·", .caption) }
                }
                if let l = meta.line { HiText(MarkdownPlain.line(l), .caption).lineLimit(2) }
            }
            ZStack(alignment: .leading) {
                HStack(spacing: 12) {
                    if approval.requiresHold {
                        HoldApproveButton(title: V4.home("approve.hold"), pressing: Bindable(stage).isHolding, progress: Bindable(stage).holdProgress,
                                          onAccessibilityActivate: { stage.confirmApproval = approval.id }) { approve() }
                            .accessibilityAction(named: V4.home("approve")) { stage.confirmApproval = approval.id }
                    } else {
                        ShButton(V4.home("approve"), variant: preselected == .no ? .outline : .default, size: .lg, fill: true) { approve() }
                    }
                    ShButton(V4.home("deny"), variant: preselected == .no ? .default : .outline, size: .lg, fill: true) { deny() }
                }
                .opacity(lingering ? 0 : 1)
                .allowsHitTesting(!lingering)
                if lingering { AnimatedCheck(size: 28, color: Color.sh.foreground).transition(.opacity) }
            }
            .padding(.top, 4)
            // 你说了「可以」：只复述、不执行。批不批准仍是一次点按（规格 8.3）。
            if let said, !lingering {
                HiText(V4.home("approval.said", said), .caption)
                    .transition(reduce ? .opacity : .blurFade(blur: Motion.td.blur2, dy: Motion.td.d4))
                    .accessibilityIdentifier("approval.said")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
    }

    private func approve() {
        guard stage.approvedLinger != approval.id else { return }
        HiHaptics.success()
        withAnimation(reduce ? nil : Motion.td.smoothOut(Motion.td.slow)) { stage.approvedLinger = approval.id }
        let id = approval.id
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(HomeMetrics.approvedLinger))
            await session.decide(id, allow: true)
            stage.approvedLinger = nil
            stage.holdProgress = 0
            stage.isHolding = false
            driver.decided(id)
        }
    }

    private func deny() {
        let id = approval.id
        Task { @MainActor in
            await session.decide(id, allow: false)
            driver.decided(id)
        }
    }
}

/// 按住批准（规格 S12）：`ShButton(outline, lg)` + 环形 `ShProgress` 1.2 s 填满；早放手取消；期间触觉渐密、完成 success。
/// 按下时置 `pressing`，菜单手势因此锁定（A13）。VoiceOver / 语音控制：默认动作 = `onAccessibilityActivate`（确认框）；视图消失时清理计时与 isHolding。
struct HoldApproveButton: View {
    let title: String
    @Binding var pressing: Bool
    @Binding var progress: Double
    /// VoiceOver / 语音控制的默认动作（双击、"点按"）：打开确认框。
    var onAccessibilityActivate: () -> Void = {}
    let onComplete: () -> Void

    @State private var ticker: Task<Void, Never>?
    @State private var fired = false
    @Environment(\.accessibilityReduceMotion) private var reduce

    var body: some View {
        ShButton(variant: .default, size: .lg, fill: true, action: {}) {
            HStack(spacing: 8) {
                ShProgress(value: progress, style: .ring(diameter: 20, onPrimary: true))
                Text(title)
            }
        }
        .allowsHitTesting(false)
        .overlay {
            Color.clear.contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { _ in begin() }.onEnded { _ in end() })
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { onAccessibilityActivate() }
        .onDisappear {          // 按住途中视图消失：不留悬空的 ticker / isHolding（否则菜单手势被永久锁住）
            ticker?.cancel(); ticker = nil
            if pressing { pressing = false }
            progress = 0
        }
    }

    private func begin() {
        guard !pressing, !fired else { return }
        pressing = true
        let start = Date()
        ticker = Task { @MainActor in
            var lastTick = 0.0
            while !Task.isCancelled {
                let t = Date().timeIntervalSince(start)
                progress = min(1, t / HomeMetrics.holdSeconds)
                // 触觉渐密：间隔 0.28 s -> 0.08 s
                let gap = 0.28 - 0.2 * progress
                if t - lastTick >= gap { HiHaptics.selection(); lastTick = t }
                if progress >= 1 {
                    fired = true
                    pressing = false
                    HiHaptics.success()
                    onComplete()
                    return
                }
                try? await Task.sleep(for: .milliseconds(16))
            }
        }
    }

    private func end() {
        guard !fired else { return }
        ticker?.cancel(); ticker = nil
        pressing = false
        withAnimation(reduce ? nil : Motion.td.smoothOut(Motion.td.fast)) { progress = 0 }
    }
}

// MARK: - 通知

struct NoticeStage: View {
    let session: NoteSession
    let driver: StageDriver
    let notice: StageNotice

    private var heavy: Bool { notice.kind == .taskDraft }
    private var muted: Bool {
        switch notice.kind { case .micDenied, .cameraDenied, .askOffline, .taskQueued: true; default: false }
    }

    var body: some View {
        let _ = LanguageModel.shared.current
        let role: HiType = notice.kind == .askOffline ? .title : .display
        VStack(alignment: .leading, spacing: 12) {
            HiTextStack(role, above: .caption) {
                HiText(V4.render(notice.title), role, ink: muted ? .muted : .primary).stageBlock()
                if let d = notice.detail { HiText(V4.render(d), .caption).lineLimit(3) }
            }
            if !notice.actions.isEmpty {
                HStack(spacing: 12) {
                    ForEach(Array(notice.actions.enumerated()), id: \.offset) { i, a in
                        if heavy {
                            ShButton(V4.render(a.title), variant: i == 0 ? .default : .outline, size: .lg, fill: notice.actions.count > 1) { driver.perform(a.id) }
                        } else {
                            ShButton(V4.render(a.title), variant: .outline, size: .sm) { driver.perform(a.id) }
                        }
                    }
                }
                .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
    }
}

extension StageDriver {
    /// 通知上的按钮（规格 S14–S18）。
    func perform(_ id: String) {
        let parts = id.split(separator: ":", maxSplits: 1).map(String.init)
        switch parts[0] {
        case "retry":
            if let a = session.stage.currentAskID { session.redoAsk(a) }
        case "retryChat": session.chat.retryLast()
        case "photo": if parts.count > 1, let s = PhotoSuggestion(rawValue: parts[1]) { answerPhoto(s) }
        case "openSettings": PermissionCoordinator.shared.openSettings()
        case "pair": session.navigate(.pairing)
        case "retrySave", "dismiss": session.notice = nil; userSent(pulse: false)
        case "send":
            guard parts.count > 1, let hub = session.hub, let rec = hub.task(parts[1]) else { userSent(pulse: false); return }
            let tid = parts[1]
            userSent(pulse: false)
            Task {
                let draft = TaskDraft(id: tid, sourceMemoryID: rec.sourceMemoryID, text: rec.title, agent: rec.agent, trust: rec.trust, dueAt: rec.dueAt)
                _ = await hub.submit(draft)
                HiHaptics.impactLight()
                session.refreshToday()
            }
        case "edit":
            let title = parts.count > 1 ? (session.hub?.task(parts[1])?.title ?? "") : ""
            userSent(pulse: false)
            session.draft = title
            session.requestFocus()
        default: break
        }
    }
}

/// 系统分享面板（文档化的原生例外：share sheet）。
@MainActor enum ShareSheet {
    static func present(_ text: String) {
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first,
              var top = scene.keyWindow?.rootViewController else { return }
        while let p = top.presentedViewController { top = p }
        let vc = UIActivityViewController(activityItems: [text], applicationActivities: nil)
        vc.popoverPresentationController?.sourceView = top.view
        top.present(vc, animated: true)
    }
}

/// The Stage occupant's frame (global) and the occupant identity it belongs to (`StageOccupant.identityKey`).
nonisolated struct OccupantFrame: Equatable, Sendable {
    var key: String = ""
    var rect: CGRect = .zero
}
