import Foundation
import HiCore

/// The three tabs of ANet Hi (ia-spec 3.1): Home, Memory, ANet. Lane ia-h0 adds the type; the tab bar (`ShTabBar`) renders it.
nonisolated enum HiTab: String, CaseIterable, Hashable, Sendable {
    case home, memory, anet

    init(_ tab: DestinationAlias.Tab) {
        switch tab {
        case .home: self = .home
        case .memory: self = .memory
        case .anet: self = .anet
        }
    }

    /// Key of the tab's title in the `Shell` catalog (ia-spec 6.11).
    var titleKey: String { "tab." + rawValue }
}

/// A screen pushed on a tab (ia-spec 3.1). Every pushed screen shows a visible Back. Ids are the local ids the phone keeps: a task is a
/// vault task id, an Inbox task `inbt_…`, an Inbox session `inbs_…` or a run of Hi `loc_…`; a computer is its agent id or, for a hub
/// agent without one, its name.
nonisolated enum Route: Hashable, Sendable {
    case task(String)
    case fullConversation(String)
    case requests
    case allTasks
    case computer(String)
    case thisPhone
    case newTask(computer: String?)
    case settings
    case settingsPage(String)
    case search(String)
    case licences

    init(_ pushed: DestinationAlias.Pushed) {
        switch pushed {
        case .allTasks: self = .allTasks
        case .requests: self = .requests
        case .settings: self = .settings
        }
    }
}

/// The part of the This phone screen to show (ia-spec 3.6: the node, its hub address and Background in one screen). Until that screen
/// ships, each part is today's drawer.
nonisolated enum ThisPhonePart: Hashable, Sendable {
    case overview, hub, background
}
