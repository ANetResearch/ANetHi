import Testing
@testable import HiCore

@Suite struct SendFocusPolicyTests {
    @Test func conversationalModesKeepTheKeyboardWhenFocused() {
        for m in [SendFocusPolicy.Mode.chat, .recall, .reply] {
            #expect(SendFocusPolicy.keepsKeyboard(mode: m, wasFocused: true), "\(m)")
        }
    }
    @Test func otherModesDismiss() {
        for m in [SendFocusPolicy.Mode.note, .remind, .task, .app] {
            #expect(!SendFocusPolicy.keepsKeyboard(mode: m, wasFocused: true), "\(m)")
        }
    }
    @Test func neverRaisesTheKeyboardWhenTheFieldWasNotFocused() {
        for m in SendFocusPolicy.Mode.allCases {
            #expect(!SendFocusPolicy.keepsKeyboard(mode: m, wasFocused: false), "\(m)")
        }
    }
    @Test func allSevenModesCovered() { #expect(SendFocusPolicy.Mode.allCases.count == 7) }
}
