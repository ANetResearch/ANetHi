import Foundation
import HiCore

/// The Devices section of the ANet tab (ia-spec 3.6): the cards and other phones of each paired Inbox's device group (query `devices`,
/// contract 1.0; `InboxQuery.devices` and `InboxCenter.devices(inbox:)` of lane ia-h4). This phone itself is listed by the tab, not
/// here. An Inbox that refuses the query adds nothing (ia-spec 8, point 3); without a paired Inbox the list is empty.
enum ANetDevices {
    /// Every listed device once, by AID, in the order the Inboxes report them.
    static func load(_ center: InboxCenter?) async -> [InboxDeviceInfo] {
        guard let center else { return [] }
        var all: [InboxDeviceInfo] = []
        for p in center.peers {
            all += await center.devices(inbox: p.aid)
        }
        return listed(all)
    }

    /// The devices the tab lists, each AID once (pure; `ComputerMergeTests`).
    nonisolated static func listed(_ all: [InboxDeviceInfo]) -> [InboxDeviceInfo] {
        var seen: Set<String> = []
        var out: [InboxDeviceInfo] = []
        for d in all where d.isListedDevice && !seen.contains(d.aid) {
            seen.insert(d.aid)
            out.append(d)
        }
        return out
    }
}
