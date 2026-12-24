import Foundation
import HiCore

/// WP-C (spec 4.1, 8.4): the switches of the resident runtime. Plain UserDefaults, no Keychain (nothing secret).
/// `harness.enabled` is false by default in every build; a Release build with the default shows the app exactly as before:
/// no task registered, nothing scheduled, `CommandBootstrap` keeps `UnpairedANetClient`.
nonisolated struct HarnessSettings: @unchecked Sendable {
    let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    static let shared = HarnessSettings()

    enum Key {
        static let enabled = "harness.enabled"
        static let remind = "harness.remind"
        static let emptyDrains = "harness.emptyDrains"
        static let pairedCache = "harness.paired"
        static let activeCache = "harness.active"
        static let lastDrainAt = "harness.lastDrainAt"
        static let pushWake = "harness.pushWake"
        static let inboxAlerts = "harness.inboxAlerts"
    }

    /// Default when the owner never touched the switch. Owner decision 2026-12-04: on, and the first launch joins the default hub in
    /// the background (`HubDefaults.nodeOnByDefault`): every phone, Debug builds included; never a simulator or a test launch.
    static var defaultEnabled: Bool { HubDefaults.nodeOnByDefault() }

    /// Master switch. DEBUG builds also accept `-HiHarness 1|0` on the command line (and `-HiSimulateWake`, which implies 1).
    var enabled: Bool {
        get {
            #if DEBUG
            if let v = Self.launchArgument("-HiHarness") { return v == "1" }
            if Self.launchArgument("-HiSimulateWake") != nil { return true }
            #endif
            return defaults.object(forKey: Key.enabled) as? Bool ?? Self.defaultEnabled
        }
        nonmutating set { defaults.set(newValue, forKey: Key.enabled) }
    }

    /// `bg.remind`: local notification when mail is waiting. Off by default; the permission is asked only when the user turns it on.
    var remind: Bool {
        get {
            #if DEBUG
            if let v = Self.launchArgument("-HiRemind") { return v == "1" }        // push e2e: visible notifications without the drawer
            #endif
            return defaults.object(forKey: Key.remind) as? Bool ?? false
        }
        nonmutating set { defaults.set(newValue, forKey: Key.remind) }
    }

    /// "Wake this phone when messages arrive": the push relay may wake this phone through Apple (design 18), also for an ANet Inbox's
    /// wake (phase 4.4). On by default (owner decisions 2026-12-04 and 2026-12-12) for a new installation and for one where the owner never
    /// set it: only the owner's own choice in the Background drawer is stored, so an earlier explicit choice, on or off, is kept. It acts
    /// only while the node switch (`enabled`) is on; the drawer says what Apple and the relay learn (`bg.push.d`). DEBUG: `-HiPush 1|0`.
    var pushWake: Bool {
        get {
            #if DEBUG
            if let v = Self.launchArgument("-HiPush") { return v == "1" }
            #endif
            return defaults.object(forKey: Key.pushWake) as? Bool ?? true
        }
        nonmutating set { defaults.set(newValue, forKey: Key.pushWake) }
    }

    /// "Notify me when a task finishes, fails or needs me" (ANet Inbox 0.4.1, feature `ring`; design "Audible push" 4.3.1): a paired
    /// Inbox may ring this phone, with sound, for its results, failures and requests while the owner is away from that computer. On by
    /// default; only the owner's own choice in the Background drawer is stored. It acts only while the push wake is wanted (`pushWake`
    /// and the node switch) and iOS lets a notification be heard. DEBUG: `-HiInboxAlerts 1|0`.
    var inboxAlerts: Bool {
        get {
            #if DEBUG
            if let v = Self.launchArgument("-HiInboxAlerts") { return v == "1" }
            #endif
            return defaults.object(forKey: Key.inboxAlerts) as? Bool ?? true
        }
        nonmutating set { defaults.set(newValue, forKey: Key.inboxAlerts) }
    }

    /// Consecutive drains that found nothing (adaptive refresh interval, spec 4.1).
    var emptyDrains: Int {
        get { defaults.integer(forKey: Key.emptyDrains) }
        nonmutating set { defaults.set(max(0, newValue), forKey: Key.emptyDrains) }
    }

    /// Cached "a peer was accepted": the answer needed while protected data is still locked (reading peers would fail then).
    var pairedCache: Bool {
        get { defaults.bool(forKey: Key.pairedCache) }
        nonmutating set { defaults.set(newValue, forKey: Key.pairedCache) }
    }

    /// Cached "a computer has accepted this phone" (hello answered or a message arrived). This is what `ANetClient.isPaired` means:
    /// tasks are only handed over once it holds, before that they stay queued (P9).
    var activeCache: Bool {
        get { defaults.bool(forKey: Key.activeCache) }
        nonmutating set { defaults.set(newValue, forKey: Key.activeCache) }
    }

    var lastDrainAt: Date? {
        get { defaults.object(forKey: Key.lastDrainAt) as? Date }
        nonmutating set { defaults.set(newValue, forKey: Key.lastDrainAt) }
    }

    #if DEBUG
    static func launchArgument(_ name: String) -> String? {
        let a = ProcessInfo.processInfo.arguments
        guard let i = a.firstIndex(of: name) else { return nil }
        return i + 1 < a.count ? a[i + 1] : ""
    }
    #endif
}
