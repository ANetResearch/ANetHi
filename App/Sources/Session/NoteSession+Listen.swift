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

    /// Routes an "Ask Hi" transcript like a typed send, `via: .voice`, without touching the draft or its attachments (except a photo
    /// Hi is asking about: then the transcript is the answer and the photo goes with it).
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
        // Round 6: while Hi asks about a photo, what is said is the answer and goes with the photo (then the photo leaves the draft).
        let photo = photoQuestion != nil
        let files = photo ? attachments.map(\.value) : []
        if !photo { ctx.attachments = [] }
        // A mode picked by hand for a typed draft is not a choice about what was just said, and it stays the draft's choice.
        let r = await router.resolveSaid(ctx)
        if r.resolved.mode == .note, !photo {
            AccessibilityNotification.Announcement(nL("Saved")).post()
            return nil
        }
        stage.interacted = true
        if photo { photosAnswered() }
        let o = await router.sendSaid(SendInput(context: ctx, attachments: files))
        if o.failed {
            if case .failed(let reason) = o.kind {
                switch reason {
                case .save: notice = .saveFailed
                case .noAgent: model.toaster.show(V4.home(computerPaired ? "run.unavailable" : "intent.noagent"))
                case .answer, .noTarget: model.toaster.show(V4.home("intent.noreply"))
                }
            }
            if photo { photoSending = nil; refreshModeWord() }      // not done: the photo stays, and Hi asks again
            return o
        }
        if photo {                                           // the attachments went with the answer; words typed meanwhile stay
            attachments = []
            if trimmedDraft == V4.home("photo.remind.draft").trimmingCharacters(in: .whitespaces) { draft = "" }
            photoSending = nil
            refreshModeWord()
        }
        store.delete(voiceID)
        store.refreshTail()
        AccessibilityNotification.Announcement(IntentCopy.line(for: o).map(V4.render) ?? nL("Saved")).post()
        try? await Task.sleep(for: .milliseconds(140))
        requestScroll("bottom", anchor: .bottom, animated: true)
        return o
    }
}
