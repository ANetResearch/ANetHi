import Foundation

// Contract 1.3 (feature `start`) on the phone: the projects of a computer and starting a task there (`task.op` `new`, ia-spec 3.5);
// and the device group of an Inbox (query `devices`, contract 1.0) for the ANet tab (ia-spec 3.6). A computer without `start` is not
// asked: its tasks go through the path without a project, which the caller chooses when the refusal is `not_supported`.

extension InboxANetClient {
    /// The features in effect with the Inbox `inbox` (its AID): those it reported that this phone declared to it, the features of 1.3
    /// only under contract 1.3 (`InboxWire.featuresInEffect`). Empty for an Inbox that is not paired.
    public nonisolated func features(of inbox: String) -> Set<String> { store.peer(inbox)?.features ?? [] }

    /// The projects and agent roles of a computer (query `projects`): nil when it does not offer them (no `start`) or did not answer.
    public func projects(inbox: String) async -> InboxProjectsReply? {
        guard features(of: inbox).contains(InboxWire.featStart) else { return nil }
        do {
            let r = try await call(inbox, InboxWire.capQuery, InboxQuery.projects, deadline: now().addingTimeInterval(Self.callBudget), background: false,
                                   as: InboxProjectsReply.self)
            reached(inbox)
            return r
        } catch {
            _ = failed(inbox, error)
            return nil
        }
    }

    /// Starts a task on the computer of Inbox `inbox` with the owner's `text`, in `project` (a key of `projects`; nil: the folder ANet
    /// Tasks) and with an agent `role` (nil: the computer's default). The task is listed at once (state `sent`, "Sending…": its meta says
    /// it is not yet accepted) with the text as its first line. Accepted: it stays listed and the computer's messages move it on.
    /// Refused: it is listed as Failed with the reason in its meta. No answer: it is not listed (if it arrived, its messages bring it).
    /// While Lock Hi is on (capture only, `HiLock`) nothing is listed or sent: the outcome is `refused(locked)`, and the caller shows
    /// that Hi is locked or keeps the text until it is unlocked.
    public func startTask(inbox: String, text: String, project: String?, role: String? = nil) async -> InboxStartOutcome {
        if lockCheck() { return .refused(Self.locked) }
        guard let p = store.peer(inbox) else { return .unavailable }
        guard let body = InboxMapping.nonEmpty(text) else { return .refused(InboxReason.textRequired) }
        guard p.features.contains(InboxWire.featStart) else { return .refused(InboxReason.notSupported) }
        let clipped = String(body.prefix(4000))
        let id = InboxIDs.newMessageID()
        let ref = InboxRefs.task(p.key, id)
        let proj = InboxMapping.nonEmpty(project), r = InboxMapping.nonEmpty(role)
        let msg = InboxMessage(id: id, kind: InboxKind.task, at: nowS, text: clipped, task: InboxTaskObject(op: "new", project: proj, role: r))
        let firstLine = clipped.split(separator: "\n", maxSplits: 1).first.map(String.init) ?? clipped
        let t0 = now()
        try? vault.upsert(TaskRecord(id: ref, title: String(firstLine.prefix(120)), agent: p.name, trust: 1, state: .sent, createdAt: t0, updatedAt: t0))
        try? store.put(InboxTaskMeta(project: proj, role: r, startedHere: true), taskRef: ref, at: t0)
        let line = InboxLogEntry(id: "\(ref)/\(id)", taskRef: ref, kind: .owner, text: clipped, at: t0, detail: nil, confirmed: false)
        try? store.append(line)
        changed([t0])
        let ack: InboxAck
        do {
            ack = try await call(inbox, InboxWire.capMessage, msg, deadline: now().addingTimeInterval(Self.callBudget), background: false, as: InboxAck.self)
        } catch InboxCallError.refused(let code) {
            refuseStart(ref, code)
            return .refused(code)
        } catch {
            try? store.forgetTask(ref)
            changed([now()])
            return .unavailable
        }
        if ack.task == "refused" || ack.accepted == false {
            let code = ack.reason ?? "refused"
            refuseStart(ref, code)
            return .refused(code)
        }
        var meta = store.taskMeta(ref) ?? InboxTaskMeta(project: proj, role: r, startedHere: true)
        meta.accepted = true
        try? store.put(meta, taskRef: ref, at: now())
        var confirmed = line
        confirmed.confirmed = true
        try? store.append(confirmed)
        touchStart(ref)
        reached(inbox)
        changed([now()])
        // The computer's task id is the message's id (`task_id`), so the row listed here is the task its messages move on.
        return .started(ref)
    }

    /// The computer refused the start: the task is Failed, with the reason kept.
    private func refuseStart(_ ref: String, _ code: String) {
        var meta = store.taskMeta(ref) ?? InboxTaskMeta(startedHere: true)
        meta.refusal = code
        try? store.put(meta, taskRef: ref, at: now())
        mutateTask(ref) { t in t.state = .failed }
        changed([now()])
    }

    private func touchStart(_ ref: String) { mutateTask(ref) { _ in } }

    /// Tests: replaces the check of Lock Hi.
    func setLockCheck(_ check: @escaping @Sendable () -> Bool) { lockCheck = check }

    /// The device group of Inbox `inbox` (query `devices`), with this phone marked. Empty when it is not paired or did not answer.
    public func devices(inbox: String) async -> [InboxDeviceInfo] {
        guard store.peer(inbox) != nil else { return [] }
        do {
            let r = try await call(inbox, InboxWire.capQuery, InboxQuery.devices, deadline: now().addingTimeInterval(Self.callBudget), background: false,
                                   as: InboxDevicesReply.self)
            reached(inbox)
            let mine = await selfAID()
            return r.devices.map { d in
                var x = d
                x.inbox = inbox
                x.isThisPhone = mine != nil && d.aid == mine
                return x
            }
        } catch {
            _ = failed(inbox, error)
            return []
        }
    }
}
