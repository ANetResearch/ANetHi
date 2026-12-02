import Foundation

// WP0 frozen contract (spec 1.4, D3, Doc13 s4.2): phases, wake reasons and schedule constants.

public enum HarnessPhase: String, Codable, Sendable { case foreground, grace, continued, refresh, processing, intent, suspended }
public enum WakeReason: String, Codable, Sendable { case launch, foreground, refresh, processing, continued, intent, notification, schedule }

public struct HarnessSchedule: Sendable {
    public static let refreshEarliest: TimeInterval = 15 * 60           // BGAppRefresh earliestBeginDate hint
    public static let processingBacklogThreshold = 50                   // BGProcessing only if the backlog is larger
    public static let emptyDrainBackoffCap: TimeInterval = 4 * 3600     // adaptive refresh interval cap
    public static let emptyDrainsBeforeBackoff = 3
    public static let refillFloor: TimeInterval = 3                     // safety margin before the system deadline
    public static let graceBudget: TimeInterval = 25                    // upper bound for the background grace period
    public static let minProviderTimeInRefresh: TimeInterval = 10       // no new provider request with less left (Doc13 s5)
}

/// Foreground poll cadence (D3). Never faster than `minimum`.
public struct PollSchedule: Sendable {
    public static let active: TimeInterval = 2          // a task awaits a reply, or the Tasks page is open
    public static let idle: TimeInterval = 20
    public static let errorBackoff: [TimeInterval] = [5, 30, 120]
    public static let minimum: TimeInterval = 2
    /// Delay before the next poll. `consecutiveErrors == 0` is the success path.
    public static func interval(active isActive: Bool, consecutiveErrors: Int = 0) -> TimeInterval {
        if consecutiveErrors > 0 { return errorBackoff[min(consecutiveErrors, errorBackoff.count) - 1] }
        return max(minimum, isActive ? active : idle)
    }
}

public struct ResidencyStatus: Sendable, Equatable {
    public var phase: HarnessPhase; public var lastDrainAt: Date?; public var lastDrainReport: DrainReport?
    public var backgroundRefreshAvailable: Bool; public var protectedDataAvailable: Bool
    public init(phase: HarnessPhase = .suspended, lastDrainAt: Date? = nil, lastDrainReport: DrainReport? = nil,
                backgroundRefreshAvailable: Bool = true, protectedDataAvailable: Bool = true) {
        self.phase = phase; self.lastDrainAt = lastDrainAt; self.lastDrainReport = lastDrainReport
        self.backgroundRefreshAvailable = backgroundRefreshAvailable; self.protectedDataAvailable = protectedDataAvailable
    }
}
