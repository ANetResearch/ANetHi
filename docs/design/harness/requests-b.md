# Requests from WP-B to other owners

Filed here because WP-B may not edit files outside its ownership.

## R-B1 (WP-C): `ask` answers need their own entry point

`HarnessEngine` has `deliverApproval` but no way to deliver the owner's answer to an `ask` park. `HarnessKernel` therefore has one extra public method:

    func deliverAnswer(askKey: String, text: String) async -> DeliverResult

The key is `"ask:" + toolCallId`. The kernel emits `runEnded(.needsInput(question:))` when an `ask` parks; WP-C must remember which tool call id belongs to the question (the `needsInput` outcome carries only the question text) or read it from `h_tool_call`. Calling it resumes the run on the next wake.

## R-B2 (WP-C / CommandHub owner): `resolve` must not forward local approvals to the ANet client

`CommandHub.resolve` calls `client.decide(...)` before it records an allow. For an approval that belongs to a pseudo task (`taskID` prefix `hrun_`) there is no remote agent. With `UnpairedANetClient` that call throws and the decision comes back `refused(.unavailable)`, so the owner could never allow anything while unpaired. The kernel tests use a client whose `decide` succeeds. Requested change: skip `client.decide` when `taskID.hasPrefix("hrun_")`.

## R-B3 (WP-C): wiring

- `hub.setApprovalObserver(ApprovalBridge(engine: kernel))` (the bridge forwards to `deliverApproval`).
- Build the kernel with `HiKernelFactory.make(directory:vault:host:auth:)`; `host` is `CommandHubHost(hub:)`.
- For peer runs use `trustCap: 0` when the peer is not the owner. Read-only tools stay available to a tainted run; every non-read-only call of a tainted run parks for approval.
- `send_task` replay is `.never`; `HiKernelFactory.Configuration.sendTaskReplaySafe` flips it once the ANet submit is proven idempotent on `taskID`.

## R-B4 (lead): deviations from Doc12 to accept or reject

- `deepseek-flash` accepts a mid-conversation `system` message (probe, 12a). The provider still folds it into the next user message by default; `ModelInfo.acceptsMidSystem` switches it.
- `SessionStore`, `Journal`, `SignalStore` are lock-based classes over one shared single-connection `HarnessDatabase`, not actors, so a session write, a journal write and a queue write can share one transaction.
- `context_edit` entries are decoded and kept but never applied.
