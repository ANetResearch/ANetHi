import Foundation
import Testing
@testable import HiCore

/// The transition table of doc 17 s2 and the delegation order of s3, as code.
@Suite struct ExecutionPlaceTests {
    typealias P = ExecutionPlace
    @Test func theTableOfTransitions() {
        let rows: [(P, PlaceEvent, P)] = [
            (.localForeground, .sceneBackground(continuedTaskActive: false), .localWakeWindow),       // grace period
            (.localForeground, .sceneBackground(continuedTaskActive: true), .localBackgroundContinued),
            (.localForeground, .continuedTaskStarted, .localForeground),                              // registered on screen, takes over when the app leaves
            (.localWakeWindow, .wakeEnded, .suspendedCheckpointed),
            (.suspendedCheckpointed, .wakeGranted, .localWakeWindow),
            (.suspendedCheckpointed, .sceneActive, .localForeground),
            (.localWakeWindow, .sceneActive, .localForeground),
            (.localBackgroundContinued, .sceneActive, .localForeground),
            (.localBackgroundContinued, .continuedTaskExpired, .suspendedCheckpointed),               // expiry and the owner's Cancel look the same
            (.localForeground, .continuedTaskExpired, .localForeground),
            (.localForeground, .delegated, .delegatedRemote),
            (.localBackgroundContinued, .delegated, .delegatedRemote),
            (.localWakeWindow, .delegated, .delegatedRemote),
            (.suspendedCheckpointed, .delegated, .suspendedCheckpointed),                             // a handoff needs a live process
            (.delegatedRemote, .sceneActive, .delegatedRemote),                                       // the work stays remote while the owner looks
            (.delegatedRemote, .wakeGranted, .delegatedRemote),                                       // a drain is not execution
            (.delegatedRemote, .delegateReturned(sceneActive: true), .localForeground),
            (.delegatedRemote, .delegateReturned(sceneActive: false), .localWakeWindow),
            (.localForeground, .delegateReturned(sceneActive: true), .localForeground),
            (.suspendedCheckpointed, .wakeEnded, .suspendedCheckpointed),
            (.localBackgroundContinued, .sceneBackground(continuedTaskActive: true), .localBackgroundContinued),
        ]
        for (from, ev, to) in rows { #expect(PlaceMachine.next(from, ev) == to, "\(from) + \(ev)") }
    }

    @Test func terminalPlacesNeverChangeAndEveryLivePlaceCanFinish() {
        let events: [PlaceEvent] = [.sceneActive, .sceneBackground(continuedTaskActive: true), .continuedTaskStarted, .continuedTaskExpired, .wakeGranted, .wakeEnded,
                                    .delegated, .delegateReturned(sceneActive: true), .runFinished(success: true), .runFinished(success: false)]
        for t in [P.completed, .failed] { for e in events { #expect(PlaceMachine.next(t, e) == t) } }
        for p in P.allCases where !p.isTerminal {
            #expect(PlaceMachine.next(p, .runFinished(success: true)) == .completed)
            #expect(PlaceMachine.next(p, .runFinished(success: false)) == .failed)
        }
    }

    @Test func onlyLocalPlacesMayStartWork() {
        #expect(P.allCases.filter(\.canRunLocally).count == 3)
        #expect(!P.delegatedRemote.canRunLocally); #expect(!P.suspendedCheckpointed.canRunLocally)
    }

    func input(_ f: (inout DelegationInput) -> Void = { _ in }) -> DelegationInput {
        var i = DelegationInput(policy: .always, authorizedAgentReachable: true, callInFlight: false, needsOwner: false, remainingNeedsPhoneOnlyTools: false, checkpointPassesPrivacy: true)
        f(&i); return i
    }

    @Test func delegationRulesAndTheirOrder() {
        #expect(DelegationPolicy.decide(input()) == .delegate(askFirst: false))
        #expect(DelegationPolicy.decide(input { $0.policy = .ask }) == .delegate(askFirst: true))
        #expect(DelegationPolicy.decide(input { $0.policy = .never }) == .suspend(reason: .ownerPolicy, retryAtBoundary: false))
        #expect(DelegationPolicy.decide(input { $0.authorizedAgentReachable = false }) == .suspend(reason: .noAuthorizedAgent, retryAtBoundary: false))
        #expect(DelegationPolicy.decide(input { $0.remainingNeedsPhoneOnlyTools = true }) == .suspend(reason: .needsPhoneOnlyTools, retryAtBoundary: false))
        #expect(DelegationPolicy.decide(input { $0.checkpointPassesPrivacy = false }) == .suspend(reason: .privacy, retryAtBoundary: false))
        #expect(DelegationPolicy.decide(input { $0.callInFlight = true }) == .suspend(reason: .callInFlight, retryAtBoundary: true), "never mid-call, ask again at the boundary")
        #expect(DelegationPolicy.decide(input { $0.needsOwner = true }) == .suspend(reason: .needsOwner, retryAtBoundary: false))
        #expect(DelegationPolicy.decide(input { $0.paused = true }) == .suspend(reason: .paused, retryAtBoundary: false))
        // a paused run is never handed over, whatever else is true; a call in flight is the weakest blocker
        #expect(DelegationPolicy.decide(input { $0.paused = true; $0.callInFlight = true; $0.policy = .never }) == .suspend(reason: .paused, retryAtBoundary: false))
        #expect(DelegationPolicy.decide(input { $0.callInFlight = true; $0.authorizedAgentReachable = false }) == .suspend(reason: .noAuthorizedAgent, retryAtBoundary: false))
    }
}
