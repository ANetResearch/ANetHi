import Foundation
import HiDesign

/// The groups of Settings (ia-spec 3.8), in the order of the index. The raw value is the id of `Route.settingsPage(<id>)`.
nonisolated enum SettingsSection: String, CaseIterable, Hashable, Sendable {
    case general, capture, hi, lock, memory, privacy, about

    /// The group's title in `V4Pages` (ia-spec 6.14).
    var titleKey: String { "settings.group." + rawValue }

    var icon: LucideIcon {
        switch self {
        case .general: .sliders
        case .capture: .mic
        case .hi: .hi
        case .lock: .lock
        case .memory: .memory
        case .privacy: .shieldCheck
        case .about: .info
        }
    }

    /// The group of a pushed route id (`Route.settingsPage`); nil for an id that is not a group.
    init?(page id: String) { self.init(rawValue: id) }

    /// The group a debug launch opens in place: `-HiSettingsPage <group>`, or the group that holds the row an earlier anchor or scene
    /// pointed at (`-HiScrollTo settings-cards`: Privacy; `-HiScene settings-agents`: Lock Screen and notifications).
    static func debugLaunch(_ arguments: [String], scene: String?) -> SettingsSection? {
        if let i = arguments.firstIndex(of: "-HiSettingsPage"), i + 1 < arguments.count { return SettingsSection(rawValue: arguments[i + 1]) }
        if let i = arguments.firstIndex(of: "-HiScrollTo"), i + 1 < arguments.count, arguments[i + 1] == "settings-cards" { return .privacy }
        if scene == "settings-agents" { return .lock }
        return nil
    }
}
