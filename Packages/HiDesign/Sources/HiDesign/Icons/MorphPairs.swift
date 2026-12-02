import Foundation

/// The closed list of allowed morph pairs (ICON-STD v1, spec 10.3.4) as data.
/// Read by `MorphIcon` (anything not listed uses the `Icon swap` cross-fade), the icon gallery, `lint-icons.sh` and the tests.
public struct MorphPair: Sendable {
    public let id: String
    public let from: LucideIcon
    public let to: LucideIcon
    /// `false` for one-way pairs (copy -> check, circle-dashed -> loader-circle -> circle-check / circle-alert, pen-line -> check).
    public let reversible: Bool
    init(_ id: String, _ from: LucideIcon, _ to: LucideIcon, reversible: Bool = true) {
        self.id = id; self.from = from; self.to = to; self.reversible = reversible
    }
}

public enum MorphPairs {
    public static let all: [MorphPair] = [
        MorphPair("plus-x", .plus, .x),
        MorphPair("mic-arrow-up", .mic, .arrowUp),
        MorphPair("arrow-up-square", .arrowUp, .stop),
        MorphPair("mic-square", .mic, .stop),
        MorphPair("mic-mic-off", .mic, .micOff),
        MorphPair("panel-left", .panelLeft, .panelLeftClose),
        MorphPair("chevron-down-up", .chevronDown, .chevronUp),
        MorphPair("chevron-right-down", .chevronRight, .chevronDown),
        MorphPair("search-x", .search, .x),
        MorphPair("copy-check", .copy, .check, reversible: false),
        MorphPair("shield", .shieldCheck, .shieldAlert),
        MorphPair("play-pause", .play, .pause),
        MorphPair("lock", .lock, .lockOpen),
        MorphPair("wifi", .wifi, .wifiOff),
        MorphPair("eye", .eye, .eyeOff),
        MorphPair("table-chart", .table2, .chartNoAxesColumn),
        MorphPair("dashed-loader", .circleDashed, .loaderCircle, reversible: false),
        MorphPair("loader-check", .loaderCircle, .circleCheck, reversible: false),
        MorphPair("loader-alert", .loaderCircle, .circleAlert, reversible: false),
        MorphPair("pen-check", .penLine, .check, reversible: false),
    ]

    /// Every allowed (from, to) direction.
    public static var directed: [(from: LucideIcon, to: LucideIcon)] {
        all.flatMap { p in p.reversible ? [(p.from, p.to), (p.to, p.from)] : [(p.from, p.to)] }
    }

    public static func allows(_ from: LucideIcon, _ to: LucideIcon) -> Bool {
        if from.name == to.name { return true }
        return all.contains { p in
            (p.from.name == from.name && p.to.name == to.name) || (p.reversible && p.from.name == to.name && p.to.name == from.name)
        }
    }
}
