import Foundation
import Security
import Testing
@testable import ANetHi

/// Doc 31 3.5. Test-only Keychain accounts and a test UserDefaults suite; never the real key.
@Suite(.serialized) struct CardKeyTests {
    nonisolated final class Box: @unchecked Sendable { var value: String? }

    func make(_ box: Box) -> CardKey {
        var k = CardKey()
        let tag = UUID().uuidString.prefix(8)
        k.builtInAccount = "test-gravitex-builtin-\(tag)"
        k.ownAccount = "test-gravitex-own-\(tag)"
        k.suite = "chat.anet.hi.tests.cardkey.\(tag)"
        k.bundled = { box.value }
        return k
    }

    func cleanup(_ k: CardKey) {
        k.useBuiltIn()
        let none = Box(); var c = k; c.bundled = { none.value }; c.bootstrap()
        if let s = k.suite { UserDefaults.standard.removePersistentDomain(forName: s) }
    }

    @Test func bundledValue() {
        #expect(CardKey.bundledValue(nil) == nil)
        #expect(CardKey.bundledValue("") == nil)
        #expect(CardKey.bundledValue("$(GRAVITEX_API_KEY)") == nil)
        #expect(CardKey.bundledValue(" test-value ") == "test-value")
    }

    @Test func bootstrapReplaceResetStatus() {
        let box = Box(); box.value = "test-builtin-one"
        let k = make(box)
        defer { cleanup(k) }
        #expect(k.status == .none)
        k.bootstrap()
        #expect(k.status == .builtIn)
        #expect(k.activeKey() == "test-builtin-one")
        // A new bundled value (new hash) is copied again.
        box.value = "test-builtin-two"
        k.bootstrap()
        #expect(k.activeKey() == "test-builtin-two")
        // Own key, then back.
        k.replace(with: "  test-own-key  ")
        #expect(k.status == .own && k.activeKey() == "test-own-key")
        k.replace(with: "   ")
        #expect(k.activeKey() == "test-own-key", "empty input does nothing")
        k.useBuiltIn()
        #expect(k.status == .builtIn && k.activeKey() == "test-builtin-two")
        // Rejected until the key changes.
        k.markRejected()
        #expect(k.status == .rejected)
        k.replace(with: "test-own-two")
        #expect(k.status == .own)
    }

    @Test func userDefaultsHoldOnlyHashesAndSource() throws {
        let box = Box(); box.value = "test-builtin-secret-value"
        let k = make(box)
        defer { cleanup(k) }
        k.bootstrap(); k.replace(with: "test-own-secret-value"); k.markRejected()
        let d = try #require(UserDefaults(suiteName: k.suite!)).dictionaryRepresentation()
        let ours = d.filter { $0.key.hasPrefix("cards.key.") }
        #expect(Set(ours.keys).isSubset(of: [CardKey.hashKey, CardKey.sourceKey, CardKey.rejectedKey]))
        for (_, v) in d {
            let s = "\(v)"
            #expect(!s.contains("test-builtin-secret-value") && !s.contains("test-own-secret-value"))
        }
        #expect(ours[CardKey.hashKey] as? String == CardKey.hash("test-builtin-secret-value"))
    }

    /// A build without a key (relay era, or an archive) never inherits an old built-in key from the Keychain.
    @Test func bundledNoneDeletesTheBuiltInAccount() {
        let box = Box(); box.value = "test-builtin-old"
        let k = make(box)
        defer { cleanup(k) }
        k.bootstrap()
        #expect(k.hasBuiltIn)
        box.value = "$(GRAVITEX_API_KEY)"
        k.bootstrap()
        #expect(!k.hasBuiltIn)
        #expect(k.status == .none)
        #expect(UserDefaults(suiteName: k.suite!)?.string(forKey: CardKey.hashKey) == nil)
    }

    /// Review fix: after a restore to a new device UserDefaults say "own" but the this-device-only own item is gone. Status, source and
    /// the key in use all agree on the built-in key, and bootstrap puts the source back.
    @Test func ownSourceWithoutTheOwnItemIsBuiltIn() {
        let box = Box(); box.value = "test-builtin-restore"
        let k = make(box)
        defer { cleanup(k) }
        k.bootstrap()
        k.replace(with: "test-own-restore")
        #expect(k.status == .own)
        SecItemDelete([kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: CardKey.service,
                       kSecAttrAccount as String: k.ownAccount] as CFDictionary)
        #expect(k.activeKey() == "test-builtin-restore")
        #expect(k.status == .builtIn)
        #expect(k.source == "builtIn")
        k.bootstrap()
        #expect(UserDefaults(suiteName: k.suite!)?.string(forKey: CardKey.sourceKey) == "builtIn")
        k.markRejected()
        #expect(k.status == .rejected)
        k.replace(with: "test-own-restore-two")
        #expect(k.status == .own, "the rejected hash was the built-in key's, not an own key's")
    }
}

