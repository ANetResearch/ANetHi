import CryptoKit
import Foundation
import SwiftUI
import Testing
import UIKit
@testable import ANetHi

// Agent presence (Live Activity / Dynamic Island): data contract, 4 KB budget, brand asset, copy, intents.

private let repoRoot = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()

@MainActor @Suite struct PresenceTests {
    typealias CS = AgentPresenceAttributes.ContentState

    private func worstCase() -> (AgentPresenceAttributes, CS) {
        let cjk = String(repeating: "谁", count: 200)
        let emoji = String(repeating: "👩‍👩‍👧‍👦", count: 200)      // grapheme clusters with many scalars
        let a = AgentPresenceAttributes(startedAt: Date(), agent: cjk)
        let s = CS(state: .needsAttention, taskTitle: cjk, stepLine: emoji, progress: .init(done: 999_999, total: 999_999),
                   place: .remote(cjk), runID: String(repeating: "r", count: 300), controls: .all, approvalID: String(repeating: "a", count: 300), risk: 2)
        return (a, s)
    }

    @Test func worstCaseStaysUnderBudget() throws {
        let (a, s) = worstCase()
        let total = try JSONEncoder().encode(a).count + JSONEncoder().encode(s).count
        #expect(total < 2048, "attributes + state = \(total) bytes; ActivityKit refuses >= 4096")
    }

    @Test func textIsClippedToTheLimits() {
        let (a, s) = worstCase()
        #expect(s.taskTitle.count <= PresenceLimits.taskTitle)
        #expect(s.stepLine.count <= PresenceLimits.stepLine)
        #expect(s.place.name?.count ?? 0 <= PresenceLimits.placeName)
        #expect(s.runID.count <= PresenceLimits.runID)
        #expect(a.agent?.count ?? 0 <= PresenceLimits.placeName)
        #expect(s.taskTitle.hasSuffix("…"))
        #expect(PresenceLimits.clip("short", 10) == "short")
    }

    @Test func codableRoundTrip() throws {
        let (_, s) = worstCase()
        let back = try JSONDecoder().decode(CS.self, from: JSONEncoder().encode(s))
        #expect(back == s)
    }

    @Test func stateTableIsClosedAndRedIsOnlyForNeedsAttention() {
        #expect(PresenceState.allCases.map(\.rawValue) == ["thinking", "working", "delegating", "waiting", "needsAttention", "paused", "completed", "failed"])
        #expect(PresenceState.allCases.filter(\.usesAccent) == [.needsAttention])
        #expect(Set(PresenceState.allCases.map { $0.glyph.name }).count == 8)           // one distinct glyph per state
        #expect(PresenceState.allCases.filter(\.isTerminal) == [.completed, .failed])
    }

    @Test func needsAttentionOutranksEveryOtherStateInTheIsland() {
        #expect(PresenceState.allCases.filter { $0 != .needsAttention }.allSatisfy { $0.relevance < PresenceState.needsAttention.relevance })
    }

    @Test func controlsFollowStateAndRunSupport() {
        func c(_ s: PresenceState, _ mask: PresenceControls = .all) -> PresenceControls { CS(state: s, taskTitle: "t", runID: "r", controls: mask).visibleControls }
        #expect(c(.working) == [.pause, .stop])
        #expect(c(.paused) == [.resume, .stop])
        #expect(c(.needsAttention) == [.stop])
        #expect(c(.completed).isEmpty && c(.failed).isEmpty)
        #expect(c(.delegating, [.stop]) == [.stop])                     // a delegated run that cannot pause
    }

    @Test func progressFraction() {
        #expect(CS.Progress(done: 3, total: 7).fraction == 3.0 / 7.0)
        #expect(CS.Progress(done: 9, total: 7).fraction == 1)
        #expect(CS.Progress(done: 0, total: 0).fraction == nil)
    }

    @Test func deepLink() {
        #expect(CS(state: .working, taskTitle: "t", runID: "run_42").deepLink.absoluteString == "hi://run/run_42")
        #expect(CS(state: .working, taskTitle: "t", runID: "a b/c").deepLink.scheme == "hi")
    }

    // MARK: brand asset

    /// Each imageset holds exactly one SVG, byte-identical to its source (doc 31 4.1 / 6.3), vector-preserving, with no appearance variant.
    @Test(arguments: [
        ("AnetSmiley", "anet-smiley-dark.svg", "d1fb180de8749a4066141ec39a53889f33e5234534cd7b2b9b0402f427be53ee"),       // official dark face
        ("AnetSmileyLight", "anet-smiley-light.svg", "76c24423a8571e23694b843b7dea9e0ce79ea2cedf2cb753911c68d6ac52da01"), // official light face
        ("AnetSmileySmall", "anet-smiley-small.svg", "370d7f3dbb1b92460b1c0a5f90034365e820803bfbb9220c799c87beef121507"), // simplified small mark
    ])
    func smileyAssetIsPresentAndByteIdentical(asset: String, file: String, sha256: String) throws {
        #expect(UIImage(named: asset) != nil)
        let dir = repoRoot.appendingPathComponent("Assets/Brand.xcassets/\(asset).imageset")
        let digest = SHA256.hash(data: try Data(contentsOf: dir.appendingPathComponent(file))).map { String(format: "%02x", $0) }.joined()
        #expect(digest == sha256)
        let contents = try String(contentsOf: dir.appendingPathComponent("Contents.json"), encoding: .utf8)
        #expect(contents.contains("preserves-vector-representation"))
        #expect(!contents.contains("appearances"))
        let svgs = try FileManager.default.contentsOfDirectory(atPath: dir.path).filter { $0.hasSuffix(".svg") }
        #expect(svgs == [file])
    }

    @Test func noPixelDraftImageset() {
        let catalog = repoRoot.appendingPathComponent("Assets/Brand.xcassets")
        let sets = (try? FileManager.default.contentsOfDirectory(atPath: catalog.path)) ?? []
        #expect(!sets.contains { $0.localizedCaseInsensitiveContains("pixel") }, "pixel draft imageset in Brand.xcassets: \(sets)")
        for needed in ["AnetSmiley.imageset", "AnetSmileyLight.imageset", "AnetSmileySmall.imageset"] { #expect(sets.contains(needed), "\(needed)") }
    }

    @Test func smileyAssetFollowsSizeAndFace() {
        func name(_ size: CGFloat, _ face: AnetSmiley.Face, _ scheme: ColorScheme) -> String {
            AnetSmiley.assetName(size: size, face: face, colorScheme: scheme)
        }
        #expect(AnetSmiley.smallThreshold == 24)
        for size: CGFloat in [16, 24] {
            for face: AnetSmiley.Face in [.auto, .dark, .light] {
                for scheme: ColorScheme in [.light, .dark] { #expect(name(size, face, scheme) == "AnetSmileySmall") }
            }
        }
        #expect(name(20, .light, .light) == "AnetSmileySmall")          // face ignored: the small mark is dark only
        #expect(name(28, .auto, .light) == "AnetSmileyLight")
        #expect(name(28, .auto, .dark) == "AnetSmiley")
        #expect(name(28, .dark, .light) == "AnetSmiley")                // the island forces the dark face
        #expect(name(28, .light, .dark) == "AnetSmileyLight")
        #expect(name(24.5, .dark, .dark) == "AnetSmiley")               // the full mark is drawn only above 24
        #expect(name(8, .light, .light) == "AnetSmileySmall")           // clamps to 16, still small
        // The island exception (owner approval 2026-12-05): the full light face at every size, never the small mark, whatever the scheme.
        for size: CGFloat in [16, 20, 24, 28] {
            for scheme: ColorScheme in [.light, .dark] { #expect(name(size, .island, scheme) == "AnetSmileyLight") }
        }
    }

    /// Doc 31 4.3 placement table (round 6): the island (compact leading, minimal, expanded leading) draws the full white face; the lock screen
    /// keeps the full mark and follows the appearance.
    @Test func smileyPlacementTable() {
        #expect(PresenceMark.size == 20 && PresenceMark.expandedSize == 28 && PresenceMark.face == .island)
        for scheme: ColorScheme in [.light, .dark] {
            #expect(AnetSmiley.assetName(size: PresenceMark.size, face: PresenceMark.face, colorScheme: scheme) == "AnetSmileyLight")
            #expect(AnetSmiley.assetName(size: PresenceMark.expandedSize, face: PresenceMark.face, colorScheme: scheme) == "AnetSmileyLight")
        }
        #expect(PresenceLockView.smileySize == 28 && PresenceLockView.smileyFace == .auto)
        #expect(AnetSmiley.assetName(size: PresenceLockView.smileySize, face: PresenceLockView.smileyFace, colorScheme: .light) == "AnetSmileyLight")
        #expect(AnetSmiley.assetName(size: PresenceLockView.smileySize, face: PresenceLockView.smileyFace, colorScheme: .dark) == "AnetSmiley")
    }

    /// Owner 2026-12-06: "the island got bigger, bad". The compact island stays as narrow as it can be (doc 33, island): the mark and its 1/4
    /// clear space fit the 36.7 pt pill height, the mark clears the pill's rounded end by its clear space, and the trailing side is one 16 pt
    /// glyph, no wider than the leading side (the pill grows by the wider of the two contents on each side).
    @Test func theCompactIslandStaysSmall() {
        let pill: CGFloat = 36.7, systemInset: CGFloat = 7.3
        let mark = PresenceMark.size, clear = mark * AnetSmiley.clearSpaceRatio
        #expect(mark / AnetSmiley.aspect + 2 * clear <= pill, "the mark and its clear space fit the pill height")
        // The corner of the mark's bounding box, measured from the centre of the pill's left end, stays at least 4.5 pt inside the end's
        // radius (4.8 pt; the drawn corner is rounded about 1 pt further in, so the 5 pt clear space holds). The 24 pt mark was 2 pt inside.
        let r = pill / 2, x = systemInset + PresenceMark.compactInset, halfH = mark / AnetSmiley.aspect / 2
        #expect(((r - x) * (r - x) + halfH * halfH).squareRoot() <= r - 4.5)
        #expect(clear == 5)
        #expect(PresenceMark.compactInset + mark <= 24, "no wider than the 24 pt mark it replaced")
        #expect(PresenceCompactTrailing.glyphSize == 16)
    }

    /// No text, ticker, dot or number in the compact island: the compact closures of the presence activity name only the mark and the glyph view.
    @Test func theCompactIslandShowsNoText() throws {
        let src = try String(contentsOf: repoRoot.appendingPathComponent("Extensions/Widgets/HiPresenceActivity.swift"), encoding: .utf8)
        let compact = try #require(src.range(of: "compactLeading:")).lowerBound
        let end = try #require(src.range(of: ".keylineTint", range: compact..<src.endIndex)).lowerBound
        let body = String(src[compact..<end]).replacingOccurrences(of: ".accessibilityLabel(Text(", with: "")
        for banned in ["Text(", "PresenceTicker", "PresenceStateBadge", "PresenceAccentDot", "stepLine", "progress", "taskTitle"] {
            #expect(!body.contains(banned), "compact / minimal must not show \(banned)")
        }
        let views = try String(contentsOf: repoRoot.appendingPathComponent("Shared/PresenceViews.swift"), encoding: .utf8)
        let trailing = try #require(views.range(of: "struct PresenceCompactTrailing")).lowerBound
        let next = try #require(views.range(of: "\n}\n", range: trailing..<views.endIndex)).upperBound
        let t = String(views[trailing..<next]).replacingOccurrences(of: ".accessibilityLabel(Text(", with: "")   // VoiceOver words are not drawn
        #expect(!t.contains("Text(") && !t.contains("PresenceAccentDot"))
    }

    /// An enum `.id` in a Live Activity view cross-fades it on every update (simulator 2026-12-06: the white mark dipped to grey at each
    /// step; no id or a String id did not). Only the ticker's String id is allowed.
    @Test func presenceViewsUseNoEnumID() throws {
        for f in ["Shared/PresenceViews.swift", "Extensions/Widgets/HiPresenceActivity.swift"] {
            let src = try String(contentsOf: repoRoot.appendingPathComponent(f), encoding: .utf8)
            let ids = src.split(separator: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") && $0.contains(".id(") }
            #expect(ids.allSatisfy { $0.contains(".id(text)") }, "\(f): \(ids)")
        }
    }

    /// The mark moves only on two state changes (nod: needs you; bounce: done), and every move ends opaque at rest.
    @Test func theMarkMovesOnlyWhenItNeedsYouOrIsDone() {
        #expect(PresenceMarkBeat(.needsAttention) == .needsYou)
        #expect(PresenceMarkBeat(.completed) == .done)
        for s: PresenceState in [.thinking, .working, .delegating, .waiting, .paused, .failed] { #expect(PresenceMarkBeat(s) == .still) }
    }

    @Test func smileyGeometryRules() {
        #expect(AnetSmiley.minimumSize == 16)
        #expect(abs(Double(AnetSmiley.aspect) - 1194.0 / 1210.0) < 1e-6)
        #expect(AnetSmiley.clearSpaceRatio == 0.25)
        let m = AnetSmiley(size: 24)
        #expect(m.margin == 6)                                   // clear space = 1/4 of the width, small mark included
        #expect(AnetSmiley(size: 16).margin == 4)
        #expect(AnetSmiley(size: 28).margin == 7)
        #expect(AnetSmiley(size: 24, clearSpace: false).margin == 0)
        #expect(abs(m.markHeight - 24 * 1210 / 1194) < 0.0001)
        #expect(AnetSmiley().size == 28)
        #expect(AnetSmiley.clamped(10) == 16)                    // the init asserts in Debug, then clamps with the same rule
        #expect(AnetSmiley.clamped(0) == 16)
        #expect(AnetSmiley.clamped(16) == 16 && AnetSmiley.clamped(30) == 30)
    }

    @Test func smileyHeaderStatesTheNewMinimum() throws {
        let src = try String(contentsOf: repoRoot.appendingPathComponent("Shared/AnetSmiley.swift"), encoding: .utf8)
        #expect(!src.contains("minimum 24 pt"))
        #expect(!src.contains("dark face on every background") && !src.contains("used on every background"))
        #expect(src.contains("full mark above 24 pt; at 16-24 pt the simplified small mark"))
        #expect(src.contains("assert(size >= Self.minimumSize"))
    }

    @Test func onlyTheSmileyViewNamesTheBrandImagesets() throws {
        let fm = FileManager.default
        var hits: [String] = []
        for dir in ["App/Sources", "Shared", "Extensions", "Packages/HiDesign/Sources", "Packages/HiKit/Sources"] {
            guard let e = fm.enumerator(at: repoRoot.appendingPathComponent(dir), includingPropertiesForKeys: nil) else { continue }
            for case let url as URL in e where url.pathExtension == "swift" {
                let rel = url.path
                guard !rel.hasSuffix("/Shared/AnetSmiley.swift"), let s = try? String(contentsOf: url, encoding: .utf8) else { continue }
                // Any imageset name as a literal (Image, UIImage(named:), a variable), the private asset constants, and the gallery-only
                // full-mark helper outside the gallery page all skip the size/face rule.
                var bad = ["\"AnetSmiley", ".darkAsset", ".lightAsset", ".smallAsset"].filter { s.contains($0) }
                if s.contains("galleryFullMark("), !rel.hasSuffix("/App/Sources/Debug/PresenceGallery.swift") { bad.append("galleryFullMark(") }
                if !bad.isEmpty { hits.append("\(url.lastPathComponent): \(bad)") }
            }
        }
        #expect(hits.isEmpty, "brand imagesets named outside AnetSmiley: \(hits)")
    }

    // MARK: copy

    @Test func everyPresenceStringHasEnglishAndChinese() throws {
        var keys = PresenceState.allCases.map(\.labelKey)
        keys += ["On this iPhone", "In the background", "On %@", "another computer", "Saved, resumes later", "Last update", "Step %lld of %lld", "ANet Hi", "Pause", "Resume", "Stop"]
        for path in ["App/Resources/Localizable.xcstrings", "Extensions/Widgets/Localizable.xcstrings"] {
            let data = try Data(contentsOf: repoRoot.appendingPathComponent(path))
            let strings = (try JSONSerialization.jsonObject(with: data) as? [String: Any])?["strings"] as? [String: [String: Any]] ?? [:]
            for k in keys {
                let loc = strings[k]?["localizations"] as? [String: [String: [String: String]]]
                #expect(loc?["en"]?["stringUnit"]?["value"] != nil, "\(path): \(k) en")
                #expect(loc?["zh-Hans"]?["stringUnit"]?["value"] != nil, "\(path): \(k) zh-Hans")
            }
        }
    }

    // MARK: intents -> controller

    private final class Spy: AgentPresenceControlling {
        var calls: [String] = []
        func pause(runID: String) async -> Bool { calls.append("pause:\(runID)"); return true }
        func resume(runID: String) async -> Bool { calls.append("resume:\(runID)"); return true }
        func stop(runID: String) async -> Bool { calls.append("stop:\(runID)"); return true }
    }

    @Test func intentsCallTheRegisteredController() async throws {
        let spy = Spy()
        HiRuntime.shared.presence = spy
        defer { HiRuntime.shared.presence = nil }
        _ = try await PausePresenceIntent(runID: "r1").perform()
        _ = try await ResumePresenceIntent(runID: "r1").perform()
        _ = try await StopPresenceIntent(runID: "r2").perform()                 // first tap: only arms (the spy has no armStop: nothing happens)
        _ = try await StopPresenceIntent(runID: "r2", confirm: true).perform()  // second tap
        #expect(spy.calls == ["pause:r1", "resume:r1", "stop:r2"])
    }

    @Test func intentsDoNothingWithoutAController() async throws {
        HiRuntime.shared.presence = nil
        _ = try await PausePresenceIntent(runID: "r1").perform()       // must not crash
    }
}
