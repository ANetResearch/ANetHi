import Foundation
import HiCore
import HiIntent
import SwiftUI

/// "Ask Hi" on Home (round 5, docs/design/ux-v4/32-round5.md, voice): what was said goes through the normal router.
extension NoteSession {
    /// Called by `start()`: the app-level capture hands its transcripts and "mic is off" to this session.
    func installListen() {
        model.listen.deliver = { [weak self] text, id in await self?.routeDictation(text, voiceID: id) }
        model.listen.onDenied = { [weak self] in self?.micDenied() }
        model.listen.vault = { [weak self] in self?.store.vault }
    }

    /// Routes an "Ask Hi" transcript like a typed send, `via: .voice`, without touching the draft or its attachments.
    ///
    /// - note: the voice memory already is the note (audio + transcript, saved before it was understood): nothing more is made.
    /// - anything else (remind, recall, chat, task, reply, app): the router does it with the transcript, and the voice memory is
    ///   moved to Recently deleted (7 days), so one utterance leaves one thing behind, not two.
    /// - the router could not do it (no agent, nothing to reply to, not saved): the voice memory stays, with the usual line.
    @discardableResult
    func routeDictation(_ text: String, voiceID: String) async -> IntentOutcome? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return nil }
        var ctx = contextInput(via: .voice)
        ctx.text = t
        ctx.attachments = []
        router.clearManual()       // a mode picked by hand for a typed draft is not a choice about what was just said
        let r = await router.resolve(ctx)
        if r.resolved.mode == .note {
            AccessibilityNotification.Announcement(nL("Saved")).post()
            return nil
        }
        stage.interacted = true
        let o = await router.send(SendInput(context: ctx, attachments: []), manual: nil)
        refreshModeWord()          // the router clears its mode word on send; a draft being typed gets its own back
        if o.failed {
            if case .failed(let reason) = o.kind {
                switch reason {
                case .save: notice = .saveFailed
                case .noAgent: model.toaster.show(V4.home(computerPaired ? "run.unavailable" : "intent.noagent"))
                case .answer, .noTarget: model.toaster.show(V4.home("intent.noreply"))
                }
            }
            return o
        }
        store.delete(voiceID)
        store.refreshTail()
        AccessibilityNotification.Announcement(IntentCopy.line(for: o).map(V4.render) ?? nL("Saved")).post()
        try? await Task.sleep(for: .milliseconds(140))
        requestScroll("bottom", anchor: .bottom, animated: true)
        return o
    }
}
