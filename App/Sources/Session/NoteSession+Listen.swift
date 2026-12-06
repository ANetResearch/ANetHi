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
        model.listen.classify = { [weak self] text in await self?.classifySaid(text) }
    }

    /// The context what was said is judged in: like a typed send `via: .voice`, without the draft's attachments (unless Hi is
    /// asking about a photo, round 6). While the recording holds the Stage, the approval or the running task it displaced is what
    /// the words answer ("可以" said to an approval is a reply).
    func saidContext(_ text: String) -> ContextInput {
        var ctx = contextInput(via: .voice)
        ctx.text = text
        if photoQuestion == nil { ctx.attachments = [] }
        if case .recording = stage.occupant, let d = stage.displacedByRecording,
           let w = stage.waiting.first(where: { $0.identityKey == d.occupant.identityKey }) {
            ctx.stage = StageMapper.snapshot(occupant: w, since: d.since, lastKept: router.lastKept, now: now)
        }
        return ctx
    }

    /// Round 7: reads a still partial transcript while the owner talks (`ListenCapture.classify`): the same router call as the send
    /// (`resolveSaid`, cached, so the final send of the same words decides at once), read as "done or not" by `SaidCompleteness`.
    func classifySaid(_ text: String) async -> UtteranceEndpointer.Verdict? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return nil }
        let r = await router.resolveSaid(saidContext(t))
        return SaidCompleteness.verdict(text: t, resolved: r.resolved, now: now)
    }

    /// Routes what was said (an "Ask Hi" capture or a Home mic recording, round 6) like a typed send, `via: .voice`, without
    /// touching the draft or its attachments. The voice memory is the source (`SendInput.source`), so the recording stays with what
    /// was made (doc 20 section 6, audio retention):
    /// - note: the voice memory is the note (audio + transcript, saved before it was understood); nothing is written again.
    /// - remind: the voice memory becomes the to-do (marked, reminder or alarm scheduled); its recording stays.
    /// - task: the task starts with the transcript; the voice memory stays as its source, tagged "Task".
    /// - anything else (recall, chat, reply, app command): the answer is what stays; the voice memory moves to Recently deleted
    ///   (7 days), so a question leaves one thing behind, not two.
    /// While Hi asks about a photo (round 6, photo), what is said is the answer: the photo goes with it and the voice memory is
    /// moved to Recently deleted, since the answer is what stays.
    /// - the router could not do it (no agent, nothing to reply to, not saved): the voice memory stays, with the usual line.
    @discardableResult
    func routeDictation(_ text: String, voiceID: String) async -> IntentOutcome? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return nil }
        // Thrown away meanwhile (Undo, Discard, deleted from the stream): nothing to act on.
        guard let m = (try? store.vault.get(id: voiceID)) ?? nil, m.deletedAt == nil else { return nil }
        let ctx = saidContext(t)
        // Round 6 (photo): while Hi asks about a photo, what is said is the answer and goes with the photo (then the photo leaves the draft).
        let photo = photoQuestion != nil
        let files = photo ? attachments.map(\.value) : []
        stage.interacted = true
        if photo { photosAnswered() }
        // A mode picked by hand for a typed draft is not a choice about what was just said, and it stays the draft's choice.
        let o = await router.sendSaid(SendInput(context: ctx, attachments: files, source: photo ? nil : voiceID))
        // The router's receipt (with Change) replaces the hold-to-talk Undo: Change -> Keep is the way back.
        if voiceUndo?.id == voiceID { voiceUndo = nil; undoTask?.cancel() }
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
            store.delete(voiceID)
        } else {
            settleVoice(o, voiceID: voiceID)
        }
        store.refreshTail()
        AccessibilityNotification.Announcement(IntentCopy.line(for: o).map(V4.render) ?? nL("Saved")).post()
        try? await Task.sleep(for: .milliseconds(140))
        requestScroll("bottom", anchor: .bottom, animated: true)
        return o
    }

    /// What stays of a voice memory after the router acted on it (also after Change within 5 s): kept as the note or the to-do;
    /// tagged as a task's source; or moved to Recently deleted when the answer is what stays. The Trace remembers the outcome.
    func settleVoice(_ o: IntentOutcome, voiceID: String) {
        if case .task = o.kind {} else if let tag = voiceTaskTags.removeValue(forKey: voiceID) { store.dismissAnnotation(tag) }
        switch o.kind {
        case .kept, .todo:
            break
        case .task:
            if voiceTaskTags[voiceID] == nil { voiceTaskTags[voiceID] = store.annotate(voiceID, kind: .entity, text: V4.home("intent.voice.task.tag")) }
        default:
            if let m = (try? store.vault.get(id: voiceID)) ?? nil, m.deletedAt == nil { store.delete(voiceID) }
        }
        voiceTraces[voiceID] = IntentCopy.line(for: o, relative: false).map {
            TraceItem(id: voiceID, entryID: voiceID, glyph: IntentCopy.glyph(for: o), text: $0, at: o.at)
        }
        lastVoiceSend = (o.id, voiceID)
    }
}
