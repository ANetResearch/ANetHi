import Foundation
import Testing
import HiCore
@testable import ANetHi

// Lane ia-h3 (ia-spec 3.8, 3.9, 3.10): the links of the system surfaces and where they go, the tap targets of notifications, the words
// of an Inbox notification, the Needs you count of the widget, the setup guide of the first launch and the groups of Settings.
// Pure functions and state only; nothing here needs a window.

@MainActor @Suite struct DeepLinkRouteTests {
    private func parse(_ s: String) -> AppDeepLink? { AppDeepLink.parse(URL(string: s)!) }

    @Test func everyLinkOfTheTableParses() {
        #expect(parse("anethi://task/inbt_k1_t9") == .task("inbt_k1_t9"))
        #expect(parse("anethi://task/inbs_k1_s2") == .task("inbs_k1_s2"))
        #expect(parse("anethi://request/inba_k1_a3") == .request("inba_k1_a3"))
        #expect(parse("anethi://request") == .request(nil))
        #expect(parse("anethi://request/") == .request(nil))
        #expect(parse("anethi://anet") == .anet)
        #expect(parse("anethi://home") == .home)
        #expect(parse("anethi://note") == .note)
        #expect(parse("hi://run/run_9") == .run("run_9"))
        #expect(parse("ANETHI://TASK/t1") == .task("t1"))                 // scheme and host are case-insensitive; the id is kept
    }

    @Test func theLegacyApprovalLinkIsARequest() {
        #expect(parse("anethi://approval/appr_1") == .request("appr_1"))
        #expect(parse("anethi://approval/") == .request(nil))            // the Live Activity of an approval without an id
        #expect(parse("anethi://approval/appr_1") == parse("anethi://request/appr_1"))
        #expect(HiLinks.request("appr 1") == URL(string: "anethi://request/appr%201"))
        #expect(parse(HiLinks.request("appr 1").absoluteString) == .request("appr 1"))
        #expect(HiLinks.request(nil) == URL(string: "anethi://request"))
        #expect(parse(HiLinks.request(nil).absoluteString) == .request(nil))
        #expect(parse(HiLinks.home.absoluteString) == .home)
    }

    @Test func pairOnlyPrefills() {
        #expect(parse("anethi://pair?code=ABCD-1234") == .pair(code: "ABCD-1234"))
        #expect(parse("anethi://pair?code=%20ab%20") == .pair(code: "ab"))
        #expect(parse("anethi://pair") == .pair(code: nil))
        #expect(parse("anethi://pair?code=") == .pair(code: nil))
        // A hub invite is itself an `anethi://pair` link: the whole link is the code the drawer reads.
        let invite = "anethi://pair?v=1&aid=bafyexample&chk=c4uu57l2"
        #expect(parse(invite) == .pair(code: invite))
        // The link only fills the field: its route is the pairing drawer, which pairs nothing until the owner confirms.
        #expect(AppDeepLink.pair(code: "x").shellRoute == .pairing)
        PairPrefill.set("x")
        #expect(PairPrefill.take() == "x")
        #expect(PairPrefill.take() == nil)                                 // taken once
    }

    @Test func badLinksAreRefused() {
        #expect(parse("https://task/abc") == nil)
        #expect(parse("anethi://other/abc") == nil)
        #expect(parse("anethi://task") == nil)
        #expect(parse("anethi://task/" + String(repeating: "a", count: AppDeepLink.maxID + 1)) == nil)
        #expect(parse("anethi://request/" + String(repeating: "a", count: AppDeepLink.maxID + 1)) == nil)
        #expect(parse("anethi://pair?code=" + String(repeating: "a", count: AppDeepLink.maxCode + 1)) == .pair(code: nil))
    }

    @Test func linksGoThroughTheOpenFunctions() {
        #expect(AppDeepLink.task("t1").shellRoute == .open(.task("t1")))
        #expect(AppDeepLink.request("inba_1").shellRoute == .request("inba_1"))
        #expect(AppDeepLink.request(nil).shellRoute == .request(""))
        #expect(AppDeepLink.anet.shellRoute == .go(.anet))
        #expect(AppDeepLink.home.shellRoute == .go(.home))
        #expect(AppDeepLink.note.shellRoute == nil)
        #expect(AppDeepLink.run("r").shellRoute == nil)
    }

    @Test func pendingRoutesOfAColdStart() {
        #expect(PendingRoute.shellRoute("ask:weather") == .ask("weather"))
        #expect(PendingRoute.shellRoute("approval:appr_1") == .request("appr_1"))
        #expect(PendingRoute.shellRoute("inbox.request:inbq_k_1") == .request("inbq_k_1"))
        #expect(PendingRoute.shellRoute("inbox.task:inbt_k_1") == .open(.task("inbt_k_1")))
        #expect(PendingRoute.shellRoute("inbox.task:") == .go(.tasks))
        #expect(PendingRoute.shellRoute("inbox.approvals") == .request(""))
        #expect(PendingRoute.shellRoute("inbox.tasks") == .go(.tasks))
        #expect(PendingRoute.shellRoute("home") == .go(.home))
        #expect(PendingRoute.shellRoute("note") == nil)                   // handled by the app model itself
    }
}

@MainActor @Suite struct NotificationTapTests {
    @Test func aTappedInboxNotificationOpensItsItem() {
        #expect(InboxWiring.tapRoute("inba_k1_a1") == .request("inba_k1_a1"))
        #expect(InboxWiring.tapRoute("inbq_k1_q1") == .request("inbq_k1_q1"))
        #expect(InboxWiring.tapRoute("inbt_k1_t1") == .open(.task("inbt_k1_t1")))
        #expect(InboxWiring.tapRoute("inbs_k1_s1") == .open(.task("inbs_k1_s1")))
        // Before the app model exists the same target travels as a string and comes back as the same route.
        for ref in ["inba_k1_a1", "inbq_k1_q1", "inbt_k1_t1"] {
            #expect(PendingRoute.shellRoute(InboxWiring.pendingTapRoute(ref)) == InboxWiring.tapRoute(ref))
        }
    }

    @Test func aHarnessNoticeOpensHome() {
        #expect(ForegroundNotice.tapRoute(identifier: LocalNotifier.Id.waiting) == "home")
        #expect(ForegroundNotice.tapRoute(identifier: LocalNotifier.Id.floor) == "home")
        #expect(ForegroundNotice.tapRoute(identifier: LocalNotifier.Id.approval) == "home")      // Home lists the request under Needs you
        #expect(PendingRoute.shellRoute("home") == .go(.home))
        #expect(ForegroundNotice.tapRoute(identifier: "chat.anet.hi.reminder.r1") == nil)      // a reminder keeps the system's default
        #expect(ForegroundNotice.tapRoute(identifier: InboxNotifier.prefix + "inba_1") == nil)  // routed by InboxWiring
    }

    @Test func theWordsOfAnInboxNotification() {
        // Previews off (the default; the lock screen shows the notification): the generic title, the kind of thing that waits.
        let plain = InboxNotice(ref: "inba_k_1", kind: .approval, agent: "Mac mini", risk: 0, urgent: false, summary: nil)
        let w = InboxNotifier.content(plain)
        #expect(w.title == V4.node("inbox.notify.title"))
        #expect(w.body == InboxNotifier.body(plain))
        #expect(!w.title.contains("Mac mini") && !w.body.contains("Mac mini"))
        // Previews on: "{kind} · {summary}", titled with the task's agent.
        let shown = InboxNotice(ref: "inbq_k_2", kind: .question, agent: "Mac mini", risk: 0, urgent: false, summary: "Which currency?")
        let s = InboxNotifier.content(shown)
        #expect(s.title == "Mac mini")
        #expect(s.body == String(format: hiL("notify.request"), locale: .hi, hiL("Question"), "Which currency?"))
        #expect(s.body.hasSuffix("Which currency?"))
        // No agent: the generic title.
        let anon = InboxNotice(ref: "inba_k_3", kind: .approvalHigh, agent: "  ", risk: 2, urgent: true, summary: "Delete 3 files")
        #expect(InboxNotifier.content(anon).title == V4.node("inbox.notify.title"))
    }

    @Test func theNotificationWordsSayANetAndTask() {
        #expect(V4.node("inbox.notify.title") != "ANet Inbox")
        for k in ["inbox.notify.approval", "inbox.notify.high", "inbox.notify.question", "inbox.notify.result", "inbox.notify.message"] {
            #expect(!V4.node(k).contains("agent"), "\(k)")
        }
    }
}

@MainActor @Suite struct WidgetCountTests {
    @Test func theWidgetCountsNeedsYouOnly() {
        let t = Date()
        let items = [
            PendingItem(id: "a1", kind: .approval, title: "Run", since: t),
            PendingItem(id: "q1", kind: .clarify, title: "Which?", since: t),
            PendingItem(id: "task_1", kind: .queued, title: "Queued", since: t),     // a queued task is not a request
            PendingItem(id: "a1", kind: .approval, title: "Run", since: t),          // the same request twice counts once
        ]
        #expect(LiveActivityBridge.needsYouCount(items) == 2)
        #expect(LiveActivityBridge.needsYouCount([]) == 0)
        #expect(hiL("widget.needsYou") != "widget.needsYou" && hiL("widget.nothing") != "widget.nothing")
    }

    /// Rule C5: the widget counts what the Home tab badge counts, runs of Hi that ask included, and drops approvals decided here.
    @Test func theWidgetCountsAskingRunsLikeTheBadge() {
        let t = Date()
        var asking = LocalAgent.Run(id: "loc_q", text: "Plan the trip", startedAt: t)
        asking.phase = .asking("Which dates?")
        var working = LocalAgent.Run(id: "loc_w", text: "Sort photos", startedAt: t)
        working.phase = .working
        #expect(LiveActivityBridge.askingRunIDs([asking, working]) == ["loc_q"])
        let items = [PendingItem(id: "a1", kind: .approval, title: "Run", since: t), PendingItem(id: "a2", kind: .approval, title: "Send", since: t)]
        #expect(LiveActivityBridge.needsYouCount([], askingRuns: ["loc_q"]) == 1)                       // a question of Hi alone
        #expect(LiveActivityBridge.needsYouCount(items, askingRuns: ["loc_q"]) == 3)
        #expect(LiveActivityBridge.needsYouCount(items, decided: ["a1"], askingRuns: ["loc_q"]) == 2)   // decided on this phone
        #expect(LiveActivityBridge.needsYouCount(items, askingRuns: ["loc_q", "loc_q"]) == 3)          // each request once
    }
}

@MainActor @Suite struct SetupGuideTests {
    private func defaults() -> UserDefaults {
        let name = "ia-h3.setup.\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name)!
        d.removePersistentDomain(forName: name)
        return d
    }

    /// A finished guide is remembered: the next launch, with the same defaults, neither shows it nor starts it again.
    @Test func aFinishedGuideStaysFinished() {
        let d = defaults()
        let g = SetupGuide(defaults: d)
        g.start(fresh: true, notificationsDecided: true, paired: true, suppressed: false)
        #expect(g.step == .ready)
        g.finish()
        let again = SetupGuide(defaults: d)
        #expect(again.isDone)
        again.start(fresh: true, notificationsDecided: false, paired: false, suppressed: false)
        #expect(!again.isShowing && again.step == nil)
    }

    /// `-HiSetupGuideKeep` lets a debug launch show the guide without forgetting that it was finished (its UI test relaunch).
    @Test func theKeepArgumentDoesNotSuppress() {
        #expect(!SetupGuide.suppressed(arguments: ["ANetHi", "-HiFixture", "empty", "-HiSetupGuideKeep"]))
    }

    @Test func threeStepsOnAFreshInstall() {
        let g = SetupGuide(defaults: defaults())
        g.start(fresh: true, notificationsDecided: false, paired: false, suppressed: false)
        #expect(g.steps == [.notifications, .pair, .ready])
        #expect(g.step == .notifications)
        #expect(g.position?.index == 1 && g.position?.count == 3)
        g.next()
        #expect(g.step == .pair)
        g.next()
        #expect(g.step == .ready)
        g.next()                                                              // Start
        #expect(g.step == nil && g.isDone)
        g.start(fresh: true, notificationsDecided: false, paired: false, suppressed: false)
        #expect(!g.isShowing)                                                 // never twice
    }

    @Test func settledStepsAreLeftOut() {
        #expect(SetupGuide.steps(notificationsDecided: true, paired: false) == [.pair, .ready])
        #expect(SetupGuide.steps(notificationsDecided: false, paired: true) == [.notifications, .ready])
        #expect(SetupGuide.steps(notificationsDecided: true, paired: true) == [.ready])
    }

    @Test func notAFirstLaunchOrADebugLaunch() {
        let d = defaults()
        let g = SetupGuide(defaults: d)
        g.start(fresh: false, notificationsDecided: false, paired: false, suppressed: false)
        #expect(!g.isShowing && g.isDone)                                     // an installation with memories: marked done, not shown
        let h = SetupGuide(defaults: defaults())
        h.start(fresh: true, notificationsDecided: false, paired: false, suppressed: true)
        #expect(!h.isShowing && !h.isDone)                                    // a test launch neither shows nor marks it
        #expect(SetupGuide.suppressed(arguments: ["ANetHi", "-HiFixture", "empty"]))
        #expect(!SetupGuide.suppressed(arguments: ["ANetHi", "-HiFixture", "empty", "-HiSetupGuide"]))
        #expect(!SetupGuide.suppressed(arguments: ["ANetHi"]))
    }

    @Test func everyStepHasItsWords() {
        for s in SetupGuide.Step.allCases {
            #expect(L(String.LocalizationValue(SetupGuideView.titleKey(s))) != SetupGuideView.titleKey(s))
            #expect(L(String.LocalizationValue(SetupGuideView.bodyKey(s))) != SetupGuideView.bodyKey(s))
        }
    }
}

@MainActor @Suite struct SettingsSectionTests {
    @Test func theGroupsOfSettingsInOrder() {
        #expect(SettingsSection.allCases == [.general, .capture, .hi, .lock, .memory, .privacy, .about])
        for s in SettingsSection.allCases {
            #expect(V4.pages(s.titleKey) != s.titleKey, "\(s.titleKey) is in V4Pages")
            #expect(SettingsSection(page: s.rawValue) == s)
        }
        #expect(SettingsSection(page: "network") == nil)                    // Network left Settings for the ANet tab
    }

    @Test func earlierAnchorsOpenTheirGroup() {
        #expect(SettingsSection.debugLaunch(["-HiSettingsPage", "capture"], scene: nil) == .capture)
        #expect(SettingsSection.debugLaunch(["-HiScrollTo", "settings-cards"], scene: "page-settings") == .privacy)
        #expect(SettingsSection.debugLaunch([], scene: "settings-agents") == .lock)
        #expect(SettingsSection.debugLaunch([], scene: "page-settings") == nil)
    }

    @Test func trustLevelsAreWords() {
        for l in 0...3 {
            let s = V4.pages("trust.s\(l)")
            #expect(!s.contains("T\(l)") && !s.lowercased().contains(" me "), "trust.s\(l)")
            #expect(!s.hasSuffix(".") && !s.hasSuffix("。"), "trust.s\(l) has no closing period (ia-spec 6.13)")
        }
    }

    /// Approvals for Hi offers only what the runs of Hi can use: LocalAgent caps Hi at level 2.
    @Test func approvalsForHiStopAtTheCapOfHi() {
        #expect(HiApprovalsSection.cap == 2)
        #expect(HiApprovalsSection.offered == [0, 1, 2])
    }

    /// ia-spec 0.2: no control for a service that is not there. Handing a task to a computer has no service yet, so the Hi group
    /// shows no delegation switch.
    @Test func theHiGroupHasNoDelegationSwitch() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let src = try String(contentsOf: root.appendingPathComponent("App/Sources/Pages/AppSettingsPage.swift"), encoding: .utf8)
        #expect(!src.contains("settings.agents.delegation"))
    }
}

/// Rule C7: the Live Activity of a run of Hi shows only the four states, and its button says Review.
@MainActor @Suite struct PresenceWordsTests {
    @Test func aRunOfHiShowsOneOfTheFourStates() {
        let words = Set(PresenceState.allCases.map(\.labelKey))
        #expect(words == ["Needs you", "Working", "state.done", "state.failed"])
        #expect(PresenceState.needsAttention.labelKey == "Needs you")
        #expect(PresenceState.paused.labelKey == "Working" && PresenceState.delegating.labelKey == "Working")
        #expect(PresenceState.completed.labelKey == "state.done" && PresenceState.failed.labelKey == "state.failed")
    }
}

/// ia-spec 3.9 and 6.14: the intent that checks for requests is named in the owner's words.
@MainActor @Suite struct IntentTitleTests {
    @Test func theIntentIsTitledCheckForNewRequests() throws {
        #expect(DrainMailboxIntent.title.key == "Check for new requests")
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let data = try Data(contentsOf: root.appendingPathComponent("App/Resources/Localizable.xcstrings"))
        let strings = (try JSONSerialization.jsonObject(with: data) as? [String: Any])?["strings"] as? [String: [String: Any]] ?? [:]
        let loc = strings["Check for new requests"]?["localizations"] as? [String: [String: [String: String]]]
        #expect(loc?["zh-Hans"]?["stringUnit"]?["value"] == "检查新请求")
    }
}
