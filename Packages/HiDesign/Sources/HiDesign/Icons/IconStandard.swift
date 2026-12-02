import SwiftUI

/// ICON-STD v1 as data (spec 10.3.1 and 10.3.3): one row per role. Read by the icon gallery and by `IconGalleryTests`.
public enum IconTone: String, Sendable, CaseIterable {
    case muted, foreground, primaryForeground, sidebarForeground, destructive
    public var color: Color {
        switch self {
        case .muted: Color.sh.mutedForeground
        case .foreground: Color.sh.foreground
        case .primaryForeground: Color.sh.primaryForeground
        case .sidebarForeground: Color.sh.sidebarForeground
        case .destructive: Color.sh.destructive
        }
    }
}

public struct IconRole: Sendable {
    public let role: String
    public let icon: LucideIcon
    public let size: CGFloat
    public let tone: IconTone
    /// Container the icon sits on (`background`, `muted`, `primary`, `accent`): the gallery paints it.
    public let onPrimary: Bool
    init(_ role: String, _ icon: LucideIcon, _ size: CGFloat, _ tone: IconTone = .muted, onPrimary: Bool = false) {
        self.role = role; self.icon = icon; self.size = size; self.tone = tone; self.onPrimary = onPrimary
    }
}

public enum IconStandard {
    /// Rows by role, ordered by size.
    public static let roles: [IconRole] = [
        IconRole("Inline, badge", .shieldCheck, 12, .muted),
        IconRole("ShItemMedia (xs, 24 box)", .fileText, 12, .muted),
        IconRole("Row disclosure chevron", .chevronRight, 16, .muted),
        IconRole("List row media", .bot, 16, .muted),
        IconRole("Button with label", .copy, 16, .foreground),
        IconRole("Menu row", .calendarDays, 16, .muted),
        IconRole("iconSm button", .refreshCw, 16, .foreground),
        IconRole("Menu row, destructive (Forget, Delete)", .trash, 16, .destructive),
        IconRole("Menu trigger", .panelLeft, 20, .foreground),
        IconRole("Plus", .plus, 20, .foreground),
        IconRole("Primary round (iconLg)", .arrowUp, 20, .primaryForeground, onPrimary: true),
        IconRole("Empty-state media", .inbox, 24, .foreground),
        IconRole("Hero (maximum)", .sparkles, 28, .foreground),
    ]

    /// Sizes the gallery draws; every entry must be in `IconStroke.allowedSizes`.
    public static let gallerySizes: [CGFloat] = [12, 16, 20, 24, 28]
    /// Display scales the gallery renders (1x, 2x, 3x) to show the pixel snap.
    public static let galleryScales: [CGFloat] = [1, 2, 3]
}
