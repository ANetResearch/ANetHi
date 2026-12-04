#if DEBUG
import Foundation
import HiCore
import HiDesign
import Observation
import SwiftUI

/// Watercolor card scenes (doc 31, 6.2). `V4HomeScenes.register()` calls `CardScenes.register()` once, inside `DebugScenes.bootstrap()`:
/// that is also where the fixture store is installed, before Home first reads `CardStores.shared.current`.
///
/// `-HiCards <variant>` picks the fixture (`FixtureCardStore`); a `cards-*` scene without it uses the variant in this table.
/// Shots: `scripts/shots.sh cards-home <scene> <en|zh-Hans> <light|dark> -HiFixture <fixture>`.
///
/// | Scene | `-HiFixture` | Cards variant | What it shows |
/// |---|---|---|---|
/// | `cards-home` | typical-day | fixture | evening greeting, three cards |
/// | `cards-one` | typical-day | fixture-one | one card |
/// | `cards-painting` | typical-day | fixture-painting | 2 ready + 1 painting, privacy line (`-HiPause wash:<f>` freezes the bloom) |
/// | `cards-answer-tall` | ask-long | fixture | a long answer: the shelf is hidden |
/// | `cards-answer-short` | ask-3-sources | fixture | a short answer: the shelf stays |
/// | `cards-typing` | typical-day | fixture | a draft in the composer: the shelf rests |
/// | `cards-menu` | typical-day | fixture | long-press menu of the first card |
/// | `cards-cap` | typical-day | fixture-cap | long-press menu, Paint again disabled, "No more cards today" |
/// | `cards-nokey` | typical-day | fixture-nokey | long-press menu with the reason label |
/// | `cards-stream` | ask-long | fixture | the long answer streams in over ~8 s (fit-rule hysteresis UI test) |
/// | `cards-moments` | typical-day | fixture | the Moments page |
/// | `cards-moments-failed` | typical-day | fixture-failed | Moments with a failed card |
/// | `cards-moments-empty` | typical-day | fixture-empty | Moments empty state |
/// | `cards-moments-off` | typical-day | fixture-off | Moments empty state, Paint cards off, Open Settings |
/// | `cards-moments-many` | typical-day | fixture-many | 60 days (performance) |
@MainActor
enum CardScenes {
    private static let defaults: [String: String] = [
        "cards-home": "fixture", "cards-one": "fixture-one", "cards-painting": "fixture-painting", "cards-answer-tall": "fixture",
        "cards-answer-short": "fixture", "cards-typing": "fixture", "cards-menu": "fixture", "cards-cap": "fixture-cap",
        "cards-nokey": "fixture-nokey", "cards-stream": "fixture", "cards-moments": "fixture", "cards-moments-failed": "fixture-failed",
        "cards-moments-empty": "fixture-empty", "cards-moments-off": "fixture-off", "cards-moments-many": "fixture-many",
    ]

    /// The fixture variant for this launch: `-HiCards <variant>`, else the `cards-*` scene's default.
    static var variant: String? {
        if let v = DebugScenes.arg("-HiCards"), FixtureCardStore.variants.contains(v) { return v }
        return DebugScenes.sceneName.flatMap { defaults[$0] }
    }

    static var fixture: FixtureCardStore? { CardStores.shared.current as? FixtureCardStore }

    static func register() {
        if let v = variant { CardStores.shared.current = FixtureCardStore(variant: v) }

        func home(_ name: String, after: (@MainActor (NoteSession) async -> Void)? = nil) {
            DebugScenes.register(name: name) { s in
                fixture?.bind(s)
                await V4HomeScenes.wait(250)
                s.stage.requestedOccupant = (.greeting(.home("hero.evening")), [])
                await after?(s)
            }
        }
        home("cards-home")
        home("cards-one")
        home("cards-painting")
        home("cards-typing") { s in
            await V4HomeScenes.wait(300)
            s.draft = LanguageStore.current == .zhHans ? "明天早上记得带伞" : "Bring the umbrella tomorrow morning"
        }
        for name in ["cards-menu", "cards-cap", "cards-nokey"] {
            home(name) { _ in
                await V4HomeScenes.wait(700)
                CardSceneState.shared.openMenuIndex = 0
                await V4HomeScenes.wait(400)
            }
        }
        for name in ["cards-answer-tall", "cards-answer-short"] {
            DebugScenes.register(name: name) { s in
                fixture?.bind(s)
                await V4HomeScenes.wait(150)
                V4HomeScenes.present(s)
            }
        }
        DebugScenes.register(name: "cards-stream") { s in
            fixture?.bind(s)
            stream(s)
        }
        for name in ["cards-moments", "cards-moments-failed", "cards-moments-empty", "cards-moments-off", "cards-moments-many"] {
            DebugScenes.register(name: name) { s in
                fixture?.bind(s)
                s.menu.destination = .moments
            }
        }
    }

    /// The main ask streams in over ~8 s after a 2 s pause (so a UI test is already watching), then finishes.
    private static func stream(_ s: NoteSession) {
        let v = s.store.vault
        guard var a = (try? v.ask(id: HomeFixtures.mainAskID)) ?? nil else { return }
        let full = a.answer
        a.answer = String(full.prefix(12)); a.state = .streaming
        try? v.upsert(a); s.refreshToday()
        V4HomeScenes.present(s)
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(2))
            let steps = 40
            for k in 1...steps {
                guard var cur = (try? v.ask(id: HomeFixtures.mainAskID)) ?? nil else { return }
                cur.answer = String(full.prefix(max(12, full.count * k / steps)))
                cur.state = k == steps ? .done : .streaming
                try? v.upsert(cur); s.refreshToday()
                try? await Task.sleep(for: .milliseconds(200))
            }
        }
    }
}

/// Scene-driven UI state the shelf picks up (Debug only): open the long-press menu of card `openMenuIndex`.
@MainActor @Observable
final class CardSceneState {
    static let shared = CardSceneState()
    var openMenuIndex: Int?
}
#endif
