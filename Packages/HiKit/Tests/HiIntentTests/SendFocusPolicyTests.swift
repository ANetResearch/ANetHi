import Testing
@testable import HiIntent

@Suite struct SendFocusPolicyTests {
    @Test func keepsKeyboardOnlyForConversationalModesWhenFocused() {
        for mode in IntentMode.allCases {
            let keep = ([.chat, .recall, .reply] as [IntentMode]).contains(mode)
            #expect(SendFocusPolicy.afterSend(mode: mode, wasFocused: true) == (keep ? .keepKeyboard : .dismissKeyboard), "focused \(mode)")
            #expect(SendFocusPolicy.afterSend(mode: mode, wasFocused: false) == .dismissKeyboard, "unfocused \(mode)")
        }
    }

    @Test func aReplyToAnApprovalDismissesSoTheTapIsTheNextThing() {
        #expect(SendFocusPolicy.afterSend(mode: .reply, wasFocused: true, stage: .approval) == .dismissKeyboard)
        for s in [StageKind.chat, .answer, .agentAsk, .note, .taskRunning] {
            #expect(SendFocusPolicy.afterSend(mode: .reply, wasFocused: true, stage: s) == .keepKeyboard, "\(s)")
        }
        #expect(SendFocusPolicy.afterSend(mode: .chat, wasFocused: true, stage: .approval) == .keepKeyboard)
    }
}
