import Foundation

/// The hub a phone uses when nobody told it another one (owner decision 2026-12-03: the production ANet hub, which also serves the push
/// relay under `/push/`). Settings > Network and a pairing invite still choose another; nothing here overrides a configured hub.
public enum HubDefaults {
    public static let productionURL = URL(string: "https://hub.agentnetwork.org.cn")!
    public static let productionHost = "hub.agentnetwork.org.cn"

    /// DEBUG builds only: `-HiDefaultHub <url>` or the environment variable `HI_DEFAULT_HUB` points the default at a local rig, so
    /// simulator runs never reach the production hub by accident. A Release build ignores both.
    public static func url(arguments: [String] = ProcessInfo.processInfo.arguments, environment: [String: String] = ProcessInfo.processInfo.environment,
                           debugBuild: Bool = HubURLPolicy.debugBuild) -> URL {
        guard debugBuild else { return productionURL }
        var raw: String?
        if let i = arguments.firstIndex(of: "-HiDefaultHub"), i + 1 < arguments.count { raw = arguments[i + 1] }
        else if let e = environment["HI_DEFAULT_HUB"], !e.isEmpty { raw = e }
        if let raw, let u = try? HubURLPolicy.validate(raw, allowLocalCleartext: true) { return u }
        return productionURL
    }

    /// True when the default is an override (a rig). The app then also configures it itself when the node is switched on; with the
    /// production default a DEBUG build does not (the person types or pastes it), so tests never register an identity at the real hub.
    public static func isOverridden(arguments: [String] = ProcessInfo.processInfo.arguments, environment: [String: String] = ProcessInfo.processInfo.environment,
                                    debugBuild: Bool = HubURLPolicy.debugBuild) -> Bool {
        url(arguments: arguments, environment: environment, debugBuild: debugBuild) != productionURL
    }

    /// Release: switching the node on configures the default hub when none is set. DEBUG: only with an override.
    public static func configuresOnEnable(arguments: [String] = ProcessInfo.processInfo.arguments, environment: [String: String] = ProcessInfo.processInfo.environment,
                                          debugBuild: Bool = HubURLPolicy.debugBuild) -> Bool {
        !debugBuild || isOverridden(arguments: arguments, environment: environment, debugBuild: debugBuild)
    }
}
