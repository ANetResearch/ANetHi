import SwiftUI
import Testing
import UIKit
@testable import HiDesign

@MainActor @Suite struct BrandTokensTests {
    private func rgb(_ c: Color, _ style: UIUserInterfaceStyle) -> UInt32 {
        let ui = UIColor(c).resolvedColor(with: UITraitCollection(userInterfaceStyle: style))
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        ui.getRed(&r, green: &g, blue: &b, alpha: &a)
        return (UInt32((r * 255).rounded()) << 16) | (UInt32((g * 255).rounded()) << 8) | UInt32((b * 255).rounded())
    }

    @Test func officialValues() {
        #expect(HiBrandHex.logoRed == 0xE93024)
        #expect(HiBrandHex.accentRed == 0xE60000)
        #expect(HiBrandHex.nearBlack == 0x0D0D0F)
        #expect(HiBrandHex.lightBackground == 0xF7F8FB)
        #expect(HiBrandHex.white == 0xFFFFFF)
    }

    @Test func tokensResolveToTheSameColourInBothAppearances() {
        let t = Color.anet
        for (c, hex) in [(t.logoRed, HiBrandHex.logoRed), (t.accentRed, HiBrandHex.accentRed), (t.nearBlack, HiBrandHex.nearBlack),
                         (t.lightBackground, HiBrandHex.lightBackground), (t.white, HiBrandHex.white)] {
            #expect(rgb(c, .light) == hex)
            #expect(rgb(c, .dark) == hex)
        }
        #expect(rgb(t.surface, .light) == HiBrandHex.lightBackground)
        #expect(rgb(t.surface, .dark) == HiBrandHex.nearBlack)
    }

    @Test func logoRedIsNotTheInterfaceRedAndShadcnTokensAreUntouched() {
        #expect(HiBrandHex.logoRed != HiBrandHex.accentRed)
        #expect(rgb(Color.sh.background, .light) == 0xFFFFFF && rgb(Color.sh.background, .dark) == 0x0A0A0A)
        #expect(rgb(Color.sh.destructive, .light) == 0xE7000B)
        #expect(rgb(Color.sh.brand, .light) == 0xF52717)
    }
}
