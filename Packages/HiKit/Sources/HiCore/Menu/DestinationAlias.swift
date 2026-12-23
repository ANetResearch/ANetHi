import Foundation

/// Where an old menu destination goes in the tab navigation (ia-spec 3.1 and 5.2). `MenuDestination` keeps its cases as aliases, so
/// stored destinations, deep links, intents and typed commands keep working. Pure; the app maps `Tab` to its `HiTab` and `Pushed` to
/// its `Route`.
///
/// | `MenuDestination` | Goes to |
/// | --- | --- |
/// | `home`, `tasks` | Home tab (`tasks` pushes All tasks) |
/// | `approvals` | Home tab, All requests pushed |
/// | `memory`, `moments`, `insights` | Memory tab, segment Notes, Moments or Insights |
/// | `agents`, `anet` | ANet tab |
/// | `settings` | Settings pushed on the current tab |
public enum DestinationAlias {
    public enum Tab: String, Sendable, Hashable, CaseIterable { case home, memory, anet }
    /// A screen pushed on top of the tab's root.
    public enum Pushed: String, Sendable, Hashable, CaseIterable { case allTasks, requests, settings }
    /// The segments of the Memory tab.
    public enum MemorySegment: String, Sendable, Hashable, CaseIterable { case notes, moments, insights }

    public struct Target: Sendable, Hashable {
        /// The tab to select; `nil` keeps the current tab (Settings is pushed where the owner is).
        public var tab: Tab?
        /// The screen to push on the tab's root; `nil` shows the root.
        public var push: Pushed?
        /// The Memory segment to show; set only for the Memory tab.
        public var segment: MemorySegment?
        public init(tab: Tab?, push: Pushed? = nil, segment: MemorySegment? = nil) {
            self.tab = tab; self.push = push; self.segment = segment
        }
    }

    public static func target(for destination: MenuDestination) -> Target {
        switch destination {
        case .home: Target(tab: .home)
        case .tasks: Target(tab: .home, push: .allTasks)
        case .approvals: Target(tab: .home, push: .requests)
        case .memory: Target(tab: .memory, segment: .notes)
        case .moments: Target(tab: .memory, segment: .moments)
        case .insights: Target(tab: .memory, segment: .insights)
        case .agents, .anet: Target(tab: .anet)
        case .settings: Target(tab: nil, push: .settings)
        }
    }
}
