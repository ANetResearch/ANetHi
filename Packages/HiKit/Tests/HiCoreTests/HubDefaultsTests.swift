import Foundation
import Testing
@testable import HiCore

@Suite struct HubDefaultsTests {
    @Test func releaseAlwaysProduction() {
        let u = HubDefaults.url(arguments: ["-HiDefaultHub", "http://127.0.0.1:18288"], environment: ["HI_DEFAULT_HUB": "http://127.0.0.1:1"], debugBuild: false)
        #expect(u.absoluteString == "https://hub.agentnetwork.org.cn" && u == HubDefaults.productionURL)
        #expect(HubDefaults.configuresOnEnable(debugBuild: false))
        #expect(!HubDefaults.isOverridden(arguments: ["-HiDefaultHub", "http://127.0.0.1:1"], debugBuild: false))
    }

    @Test func debugOverride() {
        #expect(HubDefaults.url(arguments: [], environment: [:], debugBuild: true) == HubDefaults.productionURL)
        #expect(HubDefaults.url(arguments: ["-HiDefaultHub", "http://127.0.0.1:18288"], environment: [:], debugBuild: true).absoluteString == "http://127.0.0.1:18288")
        #expect(HubDefaults.url(arguments: [], environment: ["HI_DEFAULT_HUB": "http://192.168.1.5:8088/x"], debugBuild: true).absoluteString == "http://192.168.1.5:8088")
        // an override that the policy refuses falls back to production; plain http to the internet is refused even in DEBUG
        #expect(HubDefaults.url(arguments: ["-HiDefaultHub", "http://example.com"], environment: [:], debugBuild: true) == HubDefaults.productionURL)
        #expect(HubDefaults.url(arguments: ["-HiDefaultHub"], environment: [:], debugBuild: true) == HubDefaults.productionURL)
        // DEBUG simulator with the production default does not configure on its own; with an override it does
        #expect(!HubDefaults.configuresOnEnable(arguments: [], environment: [:], debugBuild: true, simulator: true))
        #expect(HubDefaults.configuresOnEnable(arguments: ["-HiDefaultHub", "http://127.0.0.1:18288"], environment: [:], debugBuild: true, simulator: true))
    }

    /// Owner decision 2026-12-04: a phone joins the default hub on first launch; simulators and tests never do.
    @Test func firstLaunchJoinsOnADeviceOnly() {
        #expect(HubDefaults.configuresOnEnable(arguments: [], environment: [:], debugBuild: true, simulator: false))
        #expect(HubDefaults.nodeOnByDefault(arguments: [], environment: [:], debugBuild: true, simulator: false))
        #expect(HubDefaults.nodeOnByDefault(arguments: [], environment: [:], debugBuild: false, simulator: false))
        #expect(!HubDefaults.nodeOnByDefault(arguments: [], environment: [:], debugBuild: true, simulator: true))
        let test = ["XCTestConfigurationFilePath": "/x.xctestconfiguration"]
        #expect(!HubDefaults.configuresOnEnable(arguments: [], environment: test, debugBuild: true, simulator: false))
        #expect(!HubDefaults.nodeOnByDefault(arguments: [], environment: test, debugBuild: false, simulator: false))
        #expect(!HubDefaults.configuresOnEnable(arguments: ["-HiScene", "intent"], environment: [:], debugBuild: true, simulator: false))
        #expect(!HubDefaults.nodeOnByDefault(arguments: ["-HiFixture", "empty"], environment: [:], debugBuild: true, simulator: false))
    }

    @Test func productionPassesThePolicy() throws {
        #expect(try HubURLPolicy.validate(HubDefaults.productionURL, allowLocalCleartext: false) == HubDefaults.productionURL)
        #expect(HubDefaults.productionURL.host() == HubDefaults.productionHost)
    }
}
