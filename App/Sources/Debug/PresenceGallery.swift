#if DEBUG
import ActivityKit
import HiCore
import HiDesign
import SwiftUI

/// DEBUG only. `-HiFixture gallery-island` (or `-HiScene gallery-island`) renders every presence state in every presentation
/// (lock screen, Dynamic Island compact / minimal / expanded) with the same views the Widgets extension ships.
///   `-HiGalleryPage island|lock`   (default island)
///   `-HiGalleryPart n`             which slice of the 8 states (island: 3 per part, lock: 2 per part)
///   `-HiGalleryState working`      one state only
///   `-HiAppearance light|dark`     page appearance (the island is always black; lock cards are drawn light AND dark in the same shot)
///   `-HiGalleryTask` / `-HiGalleryArmed`  the opt-in task line on the cards / Stop armed on every card
///   `-HiPresenceLive thinking|working|…|script`  also start a REAL Live Activity (system island / lock screen) with that state;
///                                `script` walks through the states every 4 s (screen-record the transitions)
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
                    IslandPill(width: 232, keyline: s.usesAccent) {
                        HStack(spacing: 0) {
                            PresenceMark().padding(.leading, 12)
                            Spacer(minLength: 126)
                            PresenceCompactTrailing(state: s).padding(.trailing, 14)
                        }
                    }
                    IslandPill(width: 37, keyline: s.usesAccent) { PresenceMark() }
                    Spacer(minLength: 0)
                }
                IslandExpanded(state: st, keyline: s.usesAccent)
            }
        }
    }
}

/// The black pill (37 pt high, fully rounded). Keyline = what `DynamicIsland.keylineTint` draws for Needs attention.
private struct IslandPill<C: View>: View {
    let width: CGFloat
    let keyline: Bool
    @ViewBuilder var content: C
    var body: some View {
        content.frame(width: width, height: 37)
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
                AnetSmiley(size: 28, clearSpace: false)
                Spacer(minLength: 126)
                PresenceStateBadge(state: state.state).presenceIsland()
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
}

/// Starts a real Live Activity from a launch argument (simulator screenshots of the real island / lock screen).
@MainActor
enum PresenceDemo {
    private static var activity: Activity<AgentPresenceAttributes>?
    private static var started = false

    static func startIfRequested() {
        print("PRESENCE existing activities=\(Activity<AgentPresenceAttributes>.activities.map { "\($0.id):\($0.activityState)" })")
        guard !started, let arg = DebugScenes.arg("-HiPresenceLive") else { return }
        started = true
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { print("PRESENCE live activities disabled"); return }
        // The real bridge ends every presence activity whose run the journal does not know (orphan cleanup at launch); start after it.
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(2))
            run(arg)
        }
    }

    private static func run(_ arg: String) {
        let order: [PresenceState] = arg == "script" ? [.thinking, .working, .delegating, .waiting, .needsAttention, .paused, .working, .completed] : [PresenceState(rawValue: arg) ?? .working]
        do {
            let first = PresenceSamples.state(order[0])
            activity = try Activity.request(attributes: PresenceSamples.attrs, content: .init(state: first, staleDate: Date().addingTimeInterval(1800)))
            print("PRESENCE started \(order[0].rawValue) id=\(activity?.id ?? "-")")
        } catch { print("PRESENCE request failed: \(error)"); return }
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
}
#endif
