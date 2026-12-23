import SwiftUI

// The tab bar of ANet Hi (ia-spec 3.1): three tabs, monochrome. The selected tab uses the strong neutral, the others the muted neutral.
// A count is a neutral pill; a mark is a neutral 6 pt dot (red is never a status colour here).

/// One tab of `ShTabBar`.
public struct ShTabBarItem<ID: Hashable>: Identifiable {
    public var id: ID
    public var title: String
    public var icon: LucideIcon
    /// The count on the tab (0: none).
    public var badge: Int
    /// What VoiceOver reads for the count ("3 requests").
    public var badgeLabel: String
    /// A neutral dot beside the icon.
    public var dot: Bool
    /// What VoiceOver reads for the dot.
    public var dotLabel: String
    /// The accessibility identifier of the tab button (UI tests).
    public var identifier: String

    public init(id: ID, title: String, icon: LucideIcon, badge: Int = 0, badgeLabel: String = "", dot: Bool = false, dotLabel: String = "",
                identifier: String = "") {
        self.id = id; self.title = title; self.icon = icon; self.badge = badge; self.badgeLabel = badgeLabel
        self.dot = dot; self.dotLabel = dotLabel; self.identifier = identifier
    }
}

/// The text of a tab's count: none at 0, the number up to 99, then "99+".
public enum ShTabBadge {
    public static func text(_ n: Int) -> String? {
        guard n > 0 else { return nil }
        return n > 99 ? "99+" : String(n)
    }
}

/// The bar. `onSelect` receives every tap, also on the selected tab (the caller returns that tab to its root).
public struct ShTabBar<ID: Hashable>: View {
    let items: [ShTabBarItem<ID>]
    let selection: ID
    let onSelect: (ID) -> Void

    public init(items: [ShTabBarItem<ID>], selection: ID, onSelect: @escaping (ID) -> Void) {
        self.items = items; self.selection = selection; self.onSelect = onSelect
    }

    nonisolated public static var height: CGFloat { 52 }

    public var body: some View {
        VStack(spacing: 0) {
            Rectangle().fill(Color.sh.border).frame(height: 1).accessibilityHidden(true)
            HStack(spacing: 0) {
                ForEach(items) { item in
                    tab(item)
                }
            }
            .frame(height: Self.height)
        }
        .background(Color.sh.background)
        .accessibilityElement(children: .contain)
    }

    private func tab(_ item: ShTabBarItem<ID>) -> some View {
        let on = item.id == selection
        return Button {
            Haptics.select()
            onSelect(item.id)
        } label: {
            VStack(spacing: 2) {
                Icon(item.icon, size: 24)
                    .overlay(alignment: .topTrailing) { mark(item) }
                Text(item.title)
                    .hiType(.caption, strong: on)
                    .lineLimit(1)
            }
            .foregroundStyle(on ? Color.sh.foreground : Color.sh.mutedForeground)
            .frame(maxWidth: .infinity, minHeight: 44)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(item.title)
        .accessibilityValue(value(item))
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityIdentifier(item.identifier)
    }

    @ViewBuilder private func mark(_ item: ShTabBarItem<ID>) -> some View {
        if let t = ShTabBadge.text(item.badge) {
            Text(t)
                .hiType(.meta, strong: true)
                .monospacedDigit()
                .foregroundStyle(Color.sh.background)
                .padding(.horizontal, 5)
                .frame(minWidth: 16, minHeight: 16)
                .background(Capsule().fill(Color.sh.foreground))
                .offset(x: 10, y: -6)
                .allowsHitTesting(false)
        } else if item.dot {
            Circle().fill(Color.sh.mutedForeground)
                .frame(width: 6, height: 6)
                .offset(x: 4, y: -2)
                .allowsHitTesting(false)
        }
    }

    private func value(_ item: ShTabBarItem<ID>) -> String {
        if item.badge > 0 { return item.badgeLabel }
        if item.dot { return item.dotLabel }
        return ""
    }
}
