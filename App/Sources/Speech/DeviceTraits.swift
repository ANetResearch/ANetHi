import Foundation

/// Hardware facts the UI adapts to (round 5).
enum DeviceTraits {
    /// The phone has an Action Button: iPhone 15 Pro / Pro Max (iPhone16,1 / 16,2) and every iPhone from the 16 family on
    /// (iPhone17,x and later, the 16e included). The 13 Pro Max (iPhone14,3) and the plain 15 (iPhone15,4 / 15,5) do not: they get the
    /// Back Tap guide. `-HiActionButton 0|1` overrides it in Debug (screenshots of both layouts on one simulator).
    static var hasActionButton: Bool {
        #if DEBUG
        let a = ProcessInfo.processInfo.arguments
        if let i = a.firstIndex(of: "-HiActionButton"), i + 1 < a.count { return a[i + 1] == "1" }
        #endif
        return hasActionButton(model: modelIdentifier)
    }

    static func hasActionButton(model id: String) -> Bool {
        guard id.hasPrefix("iPhone") else { return false }
        let parts = id.dropFirst("iPhone".count).split(separator: ",").compactMap { Int($0) }
        guard parts.count == 2 else { return false }
        return parts[0] >= 17 || (parts[0] == 16 && (1...2).contains(parts[1]))
    }

    /// `iPhone14,3`; on the simulator, the simulated model.
    static var modelIdentifier: String {
        if let sim = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] { return sim }
        var u = utsname()
        uname(&u)
        return withUnsafeBytes(of: &u.machine) { raw in String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self) }
    }
}
