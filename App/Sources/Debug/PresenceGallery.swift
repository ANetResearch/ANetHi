#if DEBUG
import ActivityKit
import HiCore
import HiDesign
import SwiftUI

/// DEBUG only. `-HiFixture gallery-island` (or `-HiScene gallery-island`) renders every presence state in every presentation
/// (lock screen, Dynamic Island compact / minimal / expanded) with the same views the Widgets extension ships.
///   `-HiGalleryPage island|lock|smiley|motion`   (default island; smiley = small-size marks on black and both faces on paper, doc 31 4;
///                                motion = the step ticker and the mark's nod / bounce on a timer, for screen recordings)
///   `-HiGalleryPart n`             which slice of the 8 states (island: 3 per part, lock: 2 per part)
///   `-HiGalleryState working`      one state only
///   `-HiAppearance light|dark`     page appearance (the island is always black; lock cards are drawn light AND dark in the same shot)
///   `-HiGalleryTask` / `-HiGalleryArmed`  the opt-in task line on the cards / Stop armed on every card
///   `-HiPresenceLive thinking|working|…|script`  also start a REAL Live Activity (system island / lock screen) with that state;
///                                `script` walks through the states every 4 s (screen-record the transitions);
///                                `research` walks a research run (the step ticker, then the done bounce); `research+alert` alerts on
///                                every update so the simulator expands the island each time (the ticker is only in the expanded view);
///                                `working+second` adds a competing activity (thinking) so the island shows compact AND minimal
struct PresenceGallery: View {
    static var requested: Bool { DebugScenes.arg("-HiFixture") == "gallery-island" || DebugScenes.arg("-HiScene") == "gallery-island" }

    private var page: String { DebugScenes.arg("-HiGalleryPage") ?? "island" }
    private var part: Int { DebugScenes.arg("-HiGalleryPart").flatMap(Int.init) ?? 0 }
    private var states: [PresenceState] {
        if let s = DebugScenes.arg("-HiGalleryState").flatMap(PresenceState.init(rawValue:)) { return [s] }
        let per = page == "lock" ? 2 : 3
        let all = PresenceState.allCases
        let from = min(part * per, all.count)
        return Array(all[from..<min(from + per, all.count)])
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                switch page {
                case "lock": lock
                case "smiley": SmileySizes()
                case "motion": MotionDemo()
                case "live": Text(verbatim: "Live Activity running: leave the app (home or lock) to see the island").font(.shMono(.xs)).foregroundStyle(Color.sh.mutedForeground)
                default: island
                }
            }
            .padding(.horizontal, 16).padding(.top, 56).padding(.bottom, 24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Color.sh.background)
        .preferredColorScheme(DebugScenes.launch.appearance)
        .task { PresenceDemo.startIfRequested() }
    }

    private func tag(_ s: String) -> some View { Text(verbatim: s).font(.shMono(.xs)).foregroundStyle(Color.sh.mutedForeground) }

    // MARK: Lock screen (light and dark in the same shot)

    @ViewBuilder private var lock: some View {
        ForEach(states, id: \.self) { s in
            let st = PresenceSamples.state(s)
            VStack(alignment: .leading, spacing: 8) {
                tag("lock · \(s.rawValue) · light")
                PresenceLockView(attrs: PresenceSamples.attrs, state: st).background(Color.anet.surface, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                    .environment(\.colorScheme, .light)
                tag("lock · \(s.rawValue) · dark")
                PresenceLockView(attrs: PresenceSamples.attrs, state: st).background(Color.anet.surface, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                    .environment(\.colorScheme, .dark)
            }
        }
    }

    // MARK: Island

    @ViewBuilder private var island: some View {
        ForEach(states, id: \.self) { s in
            let st = PresenceSamples.state(s)
            VStack(alignment: .leading, spacing: 8) {
                tag("island · \(s.rawValue)")
                HStack(alignment: .center, spacing: 16) {
                    IslandPill(width: IslandGeometry.compactWidth, keyline: s.usesAccent) {
                        HStack(spacing: 0) {
                            PresenceMark(state: s, inset: PresenceMark.compactInset).padding(.leading, IslandGeometry.regionInset)
                            Spacer(minLength: 0)
                            PresenceCompactTrailing(state: s).padding(.trailing, IslandGeometry.regionInset)
                        }
                    }
                    IslandPill(width: IslandGeometry.height, keyline: s.usesAccent) { PresenceMark(state: s) }
                    Spacer(minLength: 0)
                }
                IslandExpanded(state: st, keyline: s.usesAccent)
            }
        }
    }
}

/// `-HiGalleryPage motion`: compact, expanded and Lock Screen driven by a timer the way the bridge drives the real card (a research run,
/// a question, the report, done), so a screen recording shows the step ticker, the nod and the bounce. Same views, transitions and
/// animations as the widget; the system's own rendering stops a few frames early (doc 33, island, section 5), the app does not.
private struct MotionDemo: View {
    @State private var i = 0
    private static let states: [AgentPresenceAttributes.ContentState] = {
        var r = PresenceSamples.research()
        r.insert(PresenceSamples.state(.needsAttention), at: r.count - 2)
        return r
    }()

    var body: some View {
        let st = Self.states[i % Self.states.count]
        VStack(alignment: .leading, spacing: 16) {
            Text(verbatim: "motion · \(i % Self.states.count) · \(st.state.rawValue)").font(.shMono(.xs)).foregroundStyle(Color.sh.mutedForeground)
            HStack(spacing: 16) {
                IslandPill(width: IslandGeometry.compactWidth, keyline: st.state.usesAccent) {
                    HStack(spacing: 0) {
                        PresenceMark(state: st.state, inset: PresenceMark.compactInset).padding(.leading, IslandGeometry.regionInset)
                        Spacer(minLength: 0)
                        PresenceCompactTrailing(state: st.state).padding(.trailing, IslandGeometry.regionInset)
                    }
                }
                IslandPill(width: IslandGeometry.height, keyline: st.state.usesAccent) { PresenceMark(state: st.state) }
            }
            IslandExpanded(state: st, keyline: st.state.usesAccent)
            PresenceLockView(attrs: PresenceSamples.attrs, state: st).background(Color.anet.surface, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        }
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2.5))
                i += 1
            }
        }
    }
}

/// `-HiGalleryPage smiley` (doc 31 4.1 / 6.3): the small marks side by side at 16, 20 and 24 pt on black (the island): the simplified small
/// mark that ships, the pixel16 draft (Debug PNG, nearest neighbour) and the full mark it replaces; then the full mark's light and dark faces at
/// 28, 32 and 48 pt on `Color.sh.background` in light and dark, with the face `.auto` picks marked "ships".
private struct SmileySizes: View {
    private static let sizes: [CGFloat] = [16, 20, 24]
    private static let large: [CGFloat] = [28, 32, 48]
    private static let pixel16: UIImage? = Bundle.main.url(forResource: "smiley-pixel16", withExtension: "png").flatMap { UIImage(contentsOfFile: $0.path) }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 14) {
                row("small simplified (ships)") { s in AnetSmiley(size: s, face: .dark, clearSpace: false) }
                row("pixel16 draft") { s in
                    if let img = Self.pixel16 {
                        Image(uiImage: img).resizable().interpolation(.none).aspectRatio(contentMode: .fit).frame(width: s, height: s)
                    } else {
                        Text(verbatim: "missing").font(.shMono(.xs)).foregroundStyle(Color.sh.mutedForeground)
                    }
                }
                row("full mark") { s in AnetSmiley.galleryFullMark(.dark, size: s) }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.black, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            .environment(\.colorScheme, .dark)
            faces(.light)
            faces(.dark)
        }
    }

    private func tag(_ s: String) -> some View { Text(verbatim: s).font(.shMono(.xs)).foregroundStyle(Color.sh.mutedForeground) }

    private func row<M: View>(_ title: String, @ViewBuilder mark: @escaping (CGFloat) -> M) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            tag(title)
            HStack(alignment: .bottom, spacing: 20) {
                ForEach(Self.sizes, id: \.self) { s in
                    VStack(spacing: 4) { mark(s); tag("\(Int(s))") }
                }
            }
        }
    }

    private func faces(_ scheme: ColorScheme) -> some View {
        let ships = AnetSmiley.assetName(size: 28, face: .auto, colorScheme: scheme)
        return VStack(alignment: .leading, spacing: 14) {
            tag("Color.sh.background · \(scheme == .light ? "light" : "dark")")
            HStack(alignment: .bottom, spacing: 24) {
                ForEach([AnetSmiley.Face.light, .dark], id: \.self) { f in
                    let name = AnetSmiley.assetName(size: 28, face: f, colorScheme: scheme)
                    VStack(alignment: .leading, spacing: 6) {
                        tag("\(f == .light ? "light" : "dark")\(name == ships ? " (ships)" : "")")
                        HStack(alignment: .bottom, spacing: 12) {
                            ForEach(Self.large, id: \.self) { s in
                                VStack(spacing: 4) { AnetSmiley(size: s, face: f, clearSpace: false); tag("\(Int(s))") }
                            }
                        }
                    }
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.sh.background, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(Color.sh.border, lineWidth: 1) }
        .environment(\.colorScheme, scheme)
    }
}

/// The black pill, fully rounded. Keyline = what `DynamicIsland.keylineTint` draws for Needs attention.
/// Geometry measured on the iPhone 18 Pro Max simulator, iOS 27.2 (doc 33 island): `IslandGeometry`.
private enum IslandGeometry {
    static let height: CGFloat = 36.7
    /// The system's inset of the compact leading / trailing regions from the pill's ends.
    static let regionInset: CGFloat = 7.3
    /// The real compact pill with this mark and glyph (measured: bare island 94.7, plain system timer activity 163).
    static let compactWidth: CGFloat = 147
}

private struct IslandPill<C: View>: View {
    let width: CGFloat
    let keyline: Bool
    @ViewBuilder var content: C
    var body: some View {
        content.frame(width: width, height: IslandGeometry.height)
            .background(Color.black, in: Capsule())
            .overlay { if keyline { Capsule().strokeBorder(Color.anet.accentRed, lineWidth: 1) } }
    }
}

private struct IslandExpanded: View {
    let state: AgentPresenceAttributes.ContentState
    let keyline: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center) {
                PresenceMark(state: state.state, size: PresenceMark.expandedSize)
                Spacer(minLength: 126)
                PresenceStateBadge(state: state.state, showsGlyph: false).presenceIsland()
            }
            PresenceExpandedBottom(state: state)
        }
        .padding(.horizontal, 18).padding(.top, 14).padding(.bottom, 12)
        .background(Color.black, in: RoundedRectangle(cornerRadius: 44, style: .continuous))
        .overlay { if keyline { RoundedRectangle(cornerRadius: 44, style: .continuous).strokeBorder(Color.anet.accentRed, lineWidth: 1) } }
    }
}

/// One sample content state per presence state, made by the REAL mapper (`PresenceMapper.content`) from a kernel status, so the gallery shows
/// the words and places that ship: generic titles by default (D1; `-HiGalleryTask` shows the opt-in task line), step lines from the catalog.
/// `-HiGalleryArmed` draws every card with Stop armed ("Tap again to stop", doc 17 s7.4).
enum PresenceSamples {
    static let attrs = AgentPresenceAttributes(startedAt: Date().addingTimeInterval(-340), agent: nil)
    static let runID = "run_demo"

    static func state(_ s: PresenceState) -> AgentPresenceAttributes.ContentState {
        let goal = "Plan the Friday review"
        func status(_ p: HiCore.PresenceState, _ step: RunStep, _ done: Int, _ planned: Int) -> RunStatus {
            RunStatus(run: HarnessRunID(raw: runID), requestID: "loc_demo", origin: .user, presence: p, step: step,
                      progress: RunProgress(done: done, planned: planned), goal: goal, since: Date())
        }
        var c = PresenceMapper.Context()
        c.showTask = ProcessInfo.processInfo.arguments.contains("-HiGalleryTask")
        c.computerName = "Office Mac"
        c.approvalRisk = { _ in 0 }
        if ProcessInfo.processInfo.arguments.contains("-HiGalleryArmed") { c.stopArmedRun = runID }
        let st: RunStatus
        switch s {
        case .thinking: st = status(.thinking, .model, 0, 1)
        case .working: c.place = .localBackgroundContinued; st = status(.working, .tool(name: "memory_search"), 3, 7)
        case .delegating: st = status(.delegating, .delegate(name: "send_task"), 2, 5)
        case .waiting: c.place = .suspendedCheckpointed; st = status(.waiting, .queued, 2, 5)
        case .needsAttention: st = status(.needsAttention, .approval(id: "appr_demo"), 4, 6)
        case .paused: c.place = .suspendedCheckpointed; st = status(.paused, .paused, 3, 7)
        case .completed: st = status(.completed, .finished(.done), 7, 7)
        case .failed: c.place = .suspendedCheckpointed; st = status(.failed, .finished(.failed(reason: "offline")), 2, 2)
        }
        return PresenceMapper.content(for: st, others: s == .working ? 1 : 0, c)
    }

    /// `-HiPresenceLive research`: a research run as the ticker sees it (search, read page 1, read page 2, write the report, done),
    /// made by the real mapper and step tally.
    static func research() -> [AgentPresenceAttributes.ContentState] {
        let steps: [(HiCore.PresenceState, RunStep, Int)] = [
            (.working, .tool(name: "web_search"), 0), (.thinking, .model, 1), (.working, .tool(name: "web_fetch"), 1),
            (.thinking, .model, 2), (.working, .tool(name: "web_fetch"), 2), (.working, .tool(name: RunStepNames.writingReport), 4),
            (.completed, .finished(.done), 5),
        ]
        var tally = PresenceStepTally()
        var c = PresenceMapper.Context()
        c.place = .localBackgroundContinued
        return steps.map { p, step, done in
            let st = RunStatus(run: HarnessRunID(raw: runID), requestID: "loc_demo", origin: .user, presence: p, step: step,
                               progress: RunProgress(done: done, planned: 5), goal: "Research", since: Date())
            tally.note(st)
            let t = tally
            c.stepOrdinal = { t.ordinal($0) }
            return PresenceMapper.content(for: st, others: 0, c)
        }
    }
}

/// Starts a real Live Activity from a launch argument (simulator screenshots of the real island / lock screen).
@MainActor
enum PresenceDemo {
    private static var activity: Activity<AgentPresenceAttributes>?
    private static var second: Activity<AgentPresenceAttributes>?
    private static var started = false

    static func startIfRequested() {
        print("PRESENCE existing activities=\(Activity<AgentPresenceAttributes>.activities.map { "\($0.id):\($0.activityState)" })")
        guard !started, let arg = DebugScenes.arg("-HiPresenceLive") else { return }
        started = true
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { print("PRESENCE live activities disabled"); return }
        // The real bridge ends every presence activity whose run the journal does not know (orphan cleanup at launch); start after it.
        Task { @MainActor in
            // One activity per shot: a card left by the previous launch would turn the island into compact + minimal.
            for a in Activity<AgentPresenceAttributes>.activities { await a.end(nil, dismissalPolicy: .immediate) }
            try? await Task.sleep(for: .seconds(2))
            run(arg)
        }
    }

    private static func run(_ raw: String) {
        let parts = raw.split(separator: "+").map(String.init)
        let arg = parts.first ?? "working"
        if arg == "research" { walk(PresenceSamples.research(), alert: parts.contains("alert")); return }
        let order: [PresenceState] = arg == "script" ? [.thinking, .working, .delegating, .waiting, .needsAttention, .paused, .working, .completed] : [PresenceState(rawValue: arg) ?? .working]
        do {
            let first = PresenceSamples.state(order[0])
            activity = try Activity.request(attributes: PresenceSamples.attrs, content: .init(state: first, staleDate: Date().addingTimeInterval(1800)))
            print("PRESENCE started \(order[0].rawValue) id=\(activity?.id ?? "-")")
        } catch { print("PRESENCE request failed: \(error)"); return }
        // `+second`: a competing activity, so the system draws one in compact and the other in minimal (doc 31 6.3 screenshot).
        if parts.contains("second") {
            do {
                second = try Activity.request(attributes: PresenceSamples.attrs, content: .init(state: PresenceSamples.state(.thinking), staleDate: Date().addingTimeInterval(1800)))
                print("PRESENCE started second thinking id=\(second?.id ?? "-")")
            } catch { print("PRESENCE second request failed: \(error)") }
        }
        // `+alert`: 6 s later the same content is sent again with an alert, which expands the island (screenshot of the expanded view).
        if parts.contains("alert"), order.count == 1, let a = activity { alertLater(a, PresenceSamples.state(order[0])) }
        guard order.count > 1, let started = activity else { return }
        nonisolated(unsafe) let act = started
        Task {
            for s in order.dropFirst() {
                try? await Task.sleep(for: .seconds(4))
                await act.update(.init(state: PresenceSamples.state(s), staleDate: Date().addingTimeInterval(1800)))
                print("PRESENCE update \(s.rawValue)")
            }
            try? await Task.sleep(for: .seconds(30))
            await act.end(nil, dismissalPolicy: .immediate)
        }
    }

    /// One real activity that goes through `states`, one update every 4 s (screen-record the ticker and the mark), then ends 30 s later.
    /// `alert`: every update alerts, so the simulator expands the island each time (the ticker is only in the expanded view and the
    /// simulator cannot long-press the island). The product alerts only on entering needs attention.
    private static func walk(_ states: [AgentPresenceAttributes.ContentState], alert: Bool = false) {
        guard let first = states.first else { return }
        do {
            activity = try Activity.request(attributes: PresenceSamples.attrs, content: .init(state: first, staleDate: Date().addingTimeInterval(1800)))
        } catch { print("PRESENCE request failed: \(error)"); return }
        guard let started = activity else { return }
        nonisolated(unsafe) let act = started
        Task {
            for s in states.dropFirst() {
                try? await Task.sleep(for: .seconds(4))
                let cfg = alert ? AlertConfiguration(title: "ANet Hi", body: "\(s.stepLine)", sound: .default) : nil
                await act.update(.init(state: s, staleDate: Date().addingTimeInterval(1800)), alertConfiguration: cfg)
                print("PRESENCE update \(s.state.rawValue) \(s.stepLine)")
            }
            try? await Task.sleep(for: .seconds(30))
            await act.end(nil, dismissalPolicy: .immediate)
        }
    }

    private static func alertLater(_ a: Activity<AgentPresenceAttributes>, _ state: AgentPresenceAttributes.ContentState) {
        nonisolated(unsafe) let act = a
        Task {
            try? await Task.sleep(for: .seconds(6))
            let alert = AlertConfiguration(title: "ANet Hi", body: "\(state.stepLine)", sound: .default)
            await act.update(.init(state: state, staleDate: Date().addingTimeInterval(1800)), alertConfiguration: alert)
            print("PRESENCE alert sent")
        }
    }
}
#endif
