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

    /// True on the iOS simulator. Simulators never join the production hub by themselves (tests and screenshots run there).
    public static var isSimulator: Bool {
        #if targetEnvironment(simulator)
        true
        #else
        false
        #endif
    }

    /// A test or a Debug fixture/scene launch: never registers an identity at the production hub.
    public static func isTestLaunch(arguments: [String] = ProcessInfo.processInfo.arguments, environment: [String: String] = ProcessInfo.processInfo.environment) -> Bool {
        environment["XCTestConfigurationFilePath"] != nil || environment["XCTestSessionIdentifier"] != nil
            || arguments.contains { ["-HiFixture", "-HiScene", "-HiHarness", "-HiHarnessFake", "-HiHarnessFaux", "-HiHarnessScript"].contains($0) }
    }

    /// Owner decision 2026-12-04: the first launch on a phone joins the default hub in the background (node on by default).
    /// Release: always. DEBUG: on a real device that is not running tests or fixtures, or with a rig override. Never on a simulator
    /// with the production default, never under tests.
    public static func configuresOnEnable(arguments: [String] = ProcessInfo.processInfo.arguments, environment: [String: String] = ProcessInfo.processInfo.environment,
                                          debugBuild: Bool = HubURLPolicy.debugBuild, simulator: Bool = HubDefaults.isSimulator) -> Bool {
        if !debugBuild { return true }
        if isOverridden(arguments: arguments, environment: environment, debugBuild: debugBuild) { return true }
        return !simulator && !isTestLaunch(arguments: arguments, environment: environment)
    }

    /// Whether the node switch starts on when the owner never touched it: same rule as `configuresOnEnable`, minus the rig
    /// override (a rig run says `-HiHarness 1` itself).
    public static func nodeOnByDefault(arguments: [String] = ProcessInfo.processInfo.arguments, environment: [String: String] = ProcessInfo.processInfo.environment,
                                       debugBuild: Bool = HubURLPolicy.debugBuild, simulator: Bool = HubDefaults.isSimulator) -> Bool {
        if isTestLaunch(arguments: arguments, environment: environment) { return false }
        return !debugBuild || !simulator
    }
}
