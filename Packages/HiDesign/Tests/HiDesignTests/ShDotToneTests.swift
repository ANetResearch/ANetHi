import SwiftUI
import Testing
@testable import HiDesign

// ia-spec 3.10 (lane ia-h3): red is not a status colour. A dot is neutral unless it is the recording dot.
// ShDot is a View, so its members are main-actor isolated; the suite runs on the main actor.

@MainActor @Suite struct ShDotToneTests {
    @Test func aDotIsNeutralByDefault() {
        #expect(ShDot(size: 6).tone == .neutral)
        #expect(ShDot(size: 8, pulsing: true).tone == .neutral)
        #expect(ShDot(size: 8, pulsing: true, tone: .recording).tone == .recording)
    }

    @Test func onlyTheRecordingDotIsRed() {
        #expect(ShDot.fill(.recording) == Color.sh.brand)
        #expect(ShDot.fill(.neutral) == Color.sh.foreground)
        #expect(ShDot.fill(.neutral) != Color.sh.brand)
    }
}
