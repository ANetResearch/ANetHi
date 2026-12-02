import Foundation
import Testing
import HiCore
@testable import ANetHi

// WP0 stub of the app-hosted unit-test target (spec 7.4). WP-C adds HarnessRuntimeTests and the Keychain tests here.
@Suite struct ANetHiTestsSmoke {
    @Test func hostAppIsLoaded() {
        #expect(Bundle.main.bundleIdentifier == "chat.anet.hi")
    }
}
