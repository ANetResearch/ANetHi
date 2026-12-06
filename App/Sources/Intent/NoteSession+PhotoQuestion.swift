import Foundation
import HiCore
import HiDesign
import HiIntent
import SwiftUI
import UIKit

/// The question Hi asks about a photo or screenshot that came without words (intent spec §7.1; round 6, owner item 3).
/// `id` = the photos it is about; `findings` = what was understood on the device.
struct PhotoAsk: Equatable {
    var id: String
    var findings: [PhotoFindings]

    var suggestions: [PhotoSuggestion] { PhotoQuestion.suggestions(for: findings) }

    /// On the Stage: the question, what Hi saw (one short thing, or nothing), the answers.
    var notice: StageNotice {
        StageNotice(kind: .question, title: .home("photo.question"), detail: PhotoAsk.sentence(PhotoQuestion.seen(findings)),
                    actions: suggestions.map { .init(title: .home("photo." + $0.rawValue), id: "photo:" + $0.rawValue) })
    }

    static func sentence(_ seen: PhotoSeen?) -> V4Sentence? {
        switch seen {
        case .link(let host): .home("photo.seen.link", .text(host))
        case .receipt: .home("photo.seen.receipt")
        case .document: .home("photo.seen.document")
        case .text(let t): .home("photo.seen.text", .text(t))
        case .people(let n): n == 1 ? .home("photo.seen.person") : .home("photo.seen.people", .int(n))
        case .scene(let s): .home("photo.seen." + s.rawValue)
        case nil: nil
        }
    }
}

extension NoteSession {
    static func isPhoto(_ a: PendingAttachment) -> Bool {
        let k = AttachmentMapping.kind(of: a.value, isScreenshot: a.isScreenshot)
        return k == .image || k == .screenshot
    }

    /// A photo or screenshot is in the draft and there are no words: Send is not offered (the primary is the mic, the mode word steps
    /// back), because a photo without words is never routed, so never silently kept. Hi asks instead.
    var awaitsWords: Bool {
        PhotoQuestion.asks(text: trimmedDraft, kinds: attachments.compactMap { AttachmentMapping.kind(of: $0.value, isScreenshot: $0.isScreenshot) })
    }

    /// Called whenever the draft or its attachments change (`refreshModeWord`). The question appears once every photo is understood
    /// (analysis runs when it is attached, <= 1.5 s) and only if the photo came without words; once asked it stays while its photos are
    /// in the draft, through typing, until it is answered, the photos are removed or sent.
    func updatePhotoQuestion() {
        let photos = attachments.filter(Self.isPhoto)
        guard !photos.isEmpty else { if photoQuestion != nil { photoQuestion = nil }; return }
        guard !photos.contains(where: \.analyzing) else { return }
        if photoQuestion == nil, !trimmedDraft.isEmpty { return }           // words came first: the words decide
        let id = photos.map(\.id).joined(separator: ",")
        if id == photoSending { return }
        let ask = PhotoAsk(id: id,
                           findings: photos.map { PhotoFindings(signals: mediaCache[$0.id] ?? $0.signals ?? .empty, isScreenshot: $0.isScreenshot) })
        if ask != photoQuestion { photoQuestion = ask }
    }

    /// A send is taking the draft's photos (typed answer or an answer under the question): the question is not asked again for them
    /// in the moment before the send clears the draft (`clearDraft` forgets this; a failed send puts the photos back and asks again).
    func photosAnswered() {
        let photos = attachments.filter(Self.isPhoto)
        guard !photos.isEmpty else { return }
        photoSending = photos.map(\.id).joined(separator: ",")
        photoQuestion = nil
    }

    /// A send that keeps the draft's photos, by hand-picked Keep, through the router (Trace, Change and undo work as for any send).
    /// Words already typed go with it; `extra` (the recognised text, the link) follows them.
    func photoKeepSend(extra: String = "") -> PreparedSend {
        let text = [trimmedDraft, extra].filter { !$0.isEmpty }.joined(separator: "\n")
        var ctx = contextInput()
        ctx.text = text
        let choice = ModeChoice(mode: .note)
        photosAnswered()
        return PreparedSend(input: SendInput(context: ctx, attachments: attachments.map(\.value)), attachments: attachments, mode: .note,
                            text: text, manual: choice.manual)
    }

    /// The owner leaves the app with the question unanswered: the photo is kept (nothing is lost if the app is then closed), and
    /// they are told so, in one line, when they come back. Runs inside a background task so the save finishes after `.background`.
    func photoQuestionLeaving() {
        guard photoQuestion != nil, !attachments.isEmpty else { return }
        let p = photoKeepSend()
        let token = BackgroundSave()
        // The expiration handler is a system callback: an explicit @Sendable closure; UIKit calls it on the main thread.
        token.id = UIApplication.shared.beginBackgroundTask(withName: "hi.photo.keep") { @Sendable in
            MainActor.assumeIsolated { token.end() }
        }
        Task { [weak self] in
            if let self, await self.perform(p) != nil { self.photoKeptWhileAway = true }
            token.end()
        }
    }

    func photoQuestionReturned() {
        guard photoKeptWhileAway else { return }
        photoKeptWhileAway = false
        model.toaster.show(V4.home("photo.kept.away"))
    }
}

/// The background task around the keep-on-leave: ended once, by the save or by expiry, whichever comes first.
@MainActor final class BackgroundSave {
    var id = UIBackgroundTaskIdentifier.invalid
    func end() {
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
        id = .invalid
    }
}

// MARK: - The answers

extension StageDriver {
    /// One of the answers under the question. Keeping answers go through the router at once; "Ask about it" and "Remind me" open the
    /// composer with that mode chosen, so the owner says the rest (typed or spoken), and it goes with the photo.
    func answerPhoto(_ s: PhotoSuggestion) {
        guard let q = session.photoQuestion else { return }
        HiHaptics.selection()
        switch s {
        case .keep, .keepText, .keepDocument, .openLink:
            let link = PhotoQuestion.link(q.findings)
            let extra: String
            switch s {
            case .keepText: extra = PhotoQuestion.keptText(q.findings)
            case .openLink: extra = link?.absoluteString ?? ""
            default: extra = ""
            }
            let receipt = q.findings.contains(where: \.isReceipt)
            let p = session.photoKeepSend(extra: extra)
            session.dismissKeyboard()
            userSent()
            if s == .openLink, let link { UIApplication.shared.open(link) }
            Task { [session] in
                guard let r = await session.perform(p), s == .keepDocument, let id = r.id else { return }
                _ = session.store.annotate(id, kind: .entity, text: V4.home(receipt ? "photo.tag.receipt" : "photo.tag.document"))
            }
        case .ask:
            session.router.preset(ModeChoice(mode: .chat), for: session.contextInput())
            session.requestFocus()
        case .remind:
            if session.trimmedDraft.isEmpty { session.draft = V4.home("photo.remind.draft") }
            session.router.preset(ModeChoice(mode: .remind), for: session.contextInput())
            session.requestFocus()
        }
    }

    // MARK: on the Stage

    static func isPhotoQuestion(_ o: StageOccupant) -> Bool {
        if case .notice(let n) = o { n.kind == .question } else { false }
    }

    /// The question takes the Stage when it is first asked (or asked about other photos): like any notice it waits behind a recording
    /// or an approval. Later, if something else took the Stage while the photo is still in the draft (a recording that was discarded,
    /// an approval), it waits in the queue and comes back when that leaves. Gone when it is answered or the photos leave the draft.
    func syncPhotoQuestion(shown: inout PhotoAsk?) {
        let isQ = Self.isPhotoQuestion
        guard let q = session.photoQuestion else {
            guard shown != nil else { return }
            shown = nil
            stage.waiting.removeAll(where: isQ)
            if isQ(stage.occupant) { apply(.userSent) }
            return
        }
        defer { shown = q }
        if isQ(stage.occupant) {
            if stage.occupant != .notice(q.notice) { stage.occupant = .notice(q.notice) }
            return
        }
        if let i = stage.waiting.firstIndex(where: isQ) {
            if stage.waiting[i] != .notice(q.notice) { stage.waiting[i] = .notice(q.notice) }
            return
        }
        if q.id != shown?.id || stage.occupant == .none { apply(.notice(q.notice)) }
        else { stage.waiting.append(.notice(q.notice)) }
    }
}
