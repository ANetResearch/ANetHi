import Foundation

/// The fixed style of every card picture (doc 31 section 3.1). The lock is verbatim from doc 30 (its two bullets joined by one space).
public enum CardStyle {
    public static let lock = "Small square watercolor illustration in one consistent hand: loose wet-on-wet washes, soft blooms and visible brush strokes, cold-press paper grain, slightly uneven pigment edges, light pencil underdrawing showing in places. Warm, gentle, cozy mood; a single quiet subject with generous white paper around it (about 40% blank), no people's faces in detail, no text, no letters, no logos, no frame."

    /// The whole prompt sent to the image service: lock, palette, subject. The title never goes in. ", no bright red" keeps Hi's alert red out.
    public static func prompt(scene: String, palette: CardPalette) -> String {
        lock + " Palette: " + paletteText(palette) + ", no bright red. Subject: " + trimmedScene(scene) + "."
    }

    /// The scene without surrounding spaces and without its trailing period(s).
    public static func trimmedScene(_ scene: String) -> String {
        var s = scene.trimmingCharacters(in: .whitespacesAndNewlines)
        while s.hasSuffix(".") { s.removeLast(); s = s.trimmingCharacters(in: .whitespaces) }
        return s
    }

    public static func paletteText(_ p: CardPalette) -> String {
        switch p {
        case .dawn: "warm apricot, pale rose and soft morning gold"
        case .honey: "honey yellow, warm ochre and cream"
        case .sage: "sage green, soft olive and warm cream"
        case .harbor: "muted teal, sea glass and a touch of coral"
        case .dusk: "dusty violet, lavender and peach"
        case .rose: "dusty rose, faded terracotta and leaf green"
        case .ink: "indigo, slate blue and warm lamp light"
        case .autumn: "burnt sienna, rust and mustard"
        }
    }
}
