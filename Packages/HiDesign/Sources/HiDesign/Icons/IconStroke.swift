import SwiftUI

/// ICON-STD v1 (spec 10.3): sizes and absolute stroke widths.
/// Sizes in points: 12 (inline, badge), 16 (rows, menus, labelled buttons, chevrons, iconSm, ShItemMedia),
/// 20 (menu trigger, plus, primary round, iconLg), 24 (empty-state media), 28 (hero, maximum). 10, 11 and 14 are forbidden.
public enum IconStroke {
    public static let allowedSizes: [CGFloat] = [12, 16, 20, 24, 28]
    public static let forbiddenSizes: [CGFloat] = [10, 11, 14]

    /// Stroke in points before pixel snapping: 12 and 16 -> 1.5, 20 -> 1.75, 24 and above -> 2.0.
    /// The argument is the BASE size token, never a Dynamic Type scaled size, so weight does not drift.
    public static func base(_ size: CGFloat) -> CGFloat {
        if size >= 24 { return 2.0 }
        if size >= 20 { return 1.75 }
        return 1.5
    }

    /// Device-pixel aligned stroke: `round(w * scale) / scale` (1.5 pt is 4.5 px at @3x and renders soft; it becomes 5 px).
    public static func forSize(_ size: CGFloat, displayScale: CGFloat = 3) -> CGFloat {
        snap(base(size), displayScale: displayScale)
    }

    public static func snap(_ w: CGFloat, displayScale: CGFloat) -> CGFloat {
        let s = max(displayScale, 1)
        return (w * s).rounded() / s
    }

    /// 12 and 16 pt glyphs beside text follow Dynamic Type up to 1.5x; 20 and above stay fixed.
    public static func scaledSize(_ base: CGFloat, factor: CGFloat) -> CGFloat {
        guard base < 20 else { return base }
        return min(base * max(factor, 1), base * 1.5).rounded()
    }

    /// Size check used by every icon initializer; a no-op in Release.
    @inline(__always) static func check(_ size: CGFloat) {
        #if DEBUG
        assert(!forbiddenSizes.contains(size), "ICON-STD v1: icon size \(size) is forbidden (use 12, 16, 20, 24 or 28)")
        #endif
    }
}

/// The two ways an icon can change: the closed morph list, or the `Icon swap` cross-fade (spec 10.3.4).
public enum IconChange: Sendable, Equatable {
    case morph, swap, instant
    /// Reduced motion: no spring, no rotation. Listed pairs degrade to an instant swap, everything else to the 150 ms cross-fade
    /// (which is itself a plain opacity change, allowed under reduced motion).
    public static func resolve(from: LucideIcon, to: LucideIcon, reduceMotion: Bool) -> IconChange {
        if reduceMotion { return MorphPairs.allows(from, to) ? .instant : .swap }
        return MorphPairs.allows(from, to) ? .morph : .swap
    }
}
