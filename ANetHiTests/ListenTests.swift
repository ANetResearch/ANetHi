import Foundation
import HiCore
import Testing
@testable import ANetHi

/// "Ask Hi" plumbing (round 5, docs/design/ux-v4/32-round5.md, voice). The capture itself runs in VoiceUITests on the simulator.
@Suite struct ListenTests {
    @Test func listenDeepLinkParses() {
        #expect(AppDeepLink.parse(URL(string: "anethi://listen")!) == .listen)
        #expect(AppDeepLink.parse(URL(string: "hi://listen")!) == .listen)
        #expect(AppDeepLink.parse(URL(string: "anethi://note")!) == .note)
    }

    /// Settings shows the Action Button guide only on phones that have the button; the 13 Pro Max gets Back Tap.
    @Test func actionButtonModels() {
        #expect(!DeviceTraits.hasActionButton(model: "iPhone14,3"))      // 13 Pro Max (the owner's second phone)
        #expect(!DeviceTraits.hasActionButton(model: "iPhone15,4"))      // 15
        #expect(DeviceTraits.hasActionButton(model: "iPhone16,1"))       // 15 Pro
        #expect(DeviceTraits.hasActionButton(model: "iPhone16,2"))       // 15 Pro Max
        #expect(DeviceTraits.hasActionButton(model: "iPhone17,5"))       // 16e
        #expect(DeviceTraits.hasActionButton(model: "iPhone18,2"))       // 17 Pro Max
        #expect(DeviceTraits.hasActionButton(model: "iPhone19,2"))       // 18 Pro Max and later
        #expect(!DeviceTraits.hasActionButton(model: "iPad16,3"))
        #expect(!DeviceTraits.hasActionButton(model: "arm64"))
    }

    /// The mic gesture adopts a capture the Action Button started, so Home's Stop / Done / Discard drive it.
    @Test func homeAdoptsAnExternalStart() {
        var m = MicGesture()
        _ = m.handle(.externalStart)
        #expect(m.isRecording && m.isLocked)
    }
}
