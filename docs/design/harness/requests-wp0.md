# Requests to WP0

Empty stub (spec 8.0). Written by the requester, applied by the owner of this file; append-only.
Format: `- [open|done] <date> <what> — <why> (<file>)`, as `docs/design/ux-v4/requests.md`.

## Notes from WP0 (2026-12-02)
- [open] 2026-12-02 `HubURLPolicy` lives in HiCore (`NodeContracts.swift`), not in `ANetNode/HubURLPolicy.swift` as spec 1.3 lists it, because `PairInvite.parse` (HiCore) and the acceptance table test need it and ANetNode may not import HiCore. WP-A: keep a private copy in ANetNode for `HubClient` (same table, `NodeContractsTests.HubURLPolicyTests` is the oracle) or have ANetHiBridge validate before calling the node. (Packages/HiKit/Sources/HiCore/Agent/NodeContracts.swift)
- [open] 2026-12-02 `NodeContractError` (invalidHubURL, invalidInvite, invalidAID, missingHub, badChecksum) is the error type the spec text calls `.invalidHubURL`. The bridge should throw it from `configureHub`/`pair`. (NodeContracts.swift)
- [open] 2026-12-02 `PairInvite.parse(_:)` has the frozen one-argument signature; the bare-AID and manual forms use the overload `parse(_:hub:hubAID:)`. (NodeContracts.swift)
- [open] 2026-12-02 `CommandHub` additions beyond spec 1.4, so nobody edits it again: `setApprovalObserver`, `registerInbound`, `completeInbound(ix:_:)` (maps `InboundResult` to the `in_<ix>` row), `CommandTexts.handedNote/deliveredNote/notAcceptingNote`, and `.delivery` events add a step line to the outbound task row. Observer is also called for auto-allow. Expiry does not notify. (ApprovalHooks.swift, CommandHub.swift)
- [open] 2026-12-02 UserNotifications is already imported by `App/Sources/Onboarding/PermissionCoordinator.swift`; `check-deps.sh` grandfathers that one file for rule 5. WP-C may move the notification code into `App/Sources/Harness`. (scripts/check-deps.sh)
- [open] 2026-12-02 `scripts/lint-copy.sh`: P9 for V4Node uses per-key rules because `task.delivered` ("Delivered") must be allowed to say delivered; `task.handed` and `pair.notyet` may not say sent or delivered. (scripts/lint-copy.sh)
- [open] 2026-12-02 Extensions (HiShare, HiWidgets) have no `PrivacyInfo.xcprivacy`; WP0 adds only `App/PrivacyInfo.xcprivacy` as listed in 8.1. Owner decision with spec 9.3 item 6. (project.yml)
