import Foundation
import NaturalLanguage

/// The only barrier between a moment and the image service (doc 31 section 2.4). Pure; runs on the **rehydrated** arguments
/// `paint_card` receives, for both callers (the consider run and task runs).
///
/// Reasons go back to the model. Several rules share one reason so the model is not taught the filter.
public enum CardGuard {
    // MARK: reasons (2.4)

    public static let plainWords = "scene: use plain common English words only, no numbers or symbols"
    public static let noNames = "scene: no proper names, places or dates"
    public static let noWriting = "scene: no writing, signs, screens or faces"
    public static let noSensitive = "scene: keep health, money and legal matters out"
    public static let noQuote = "scene: do not quote the owner"
    public static let oneSentence = "scene: one short sentence"
    public static let titleEnglish = "title: 2 to 4 English words, at most 16 letters, no numbers"
    public static let titleChinese = "title: 2 to 6 Chinese characters"
    public static let titleNames = "title: no names"
    public static let titleLanguage = "title: wrong language"
    public static func kindReason(_ offered: [CardKind]) -> String { "kind: use one of: " + offered.map(\.rawValue).joined(separator: ", ") }

    /// Validates one call. `language` is `en` or `zh-Hans`; `originals` are the run's redaction originals (rule 7).
    /// Returns nil when the call may go ahead, else the rejection text (`<field>: <reason>`).
    public static func validate(scene: String, title: String, kind: String, language: String, offered: [CardKind], moment: String, originals: [String]) -> String? {
        if let r = checkScene(scene, moment: moment, originals: originals) { return r }
        guard let k = CardKind(rawValue: kind), offered.contains(k) else { return kindReason(offered) }
        return checkTitle(title, language: language, moment: moment, originals: originals)
    }

    // MARK: scene

    public static func checkScene(_ raw: String, moment: String, originals: [String]) -> String? {
        let scene = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let tokens = words(scene)
        // 1. length and word count
        guard (12...160).contains(scene.count), (3...28).contains(tokens.count) else { return oneSentence }
        // 2. characters: only A-Z a-z space , . ' -
        guard scene.unicodeScalars.allSatisfy({ allowedScalars.contains($0) }) else { return plainWords }
        // 3. capitalised word after the first (proper-noun heuristic); "I" excepted
        for t in tokens.dropFirst() where t != "I" {
            if let f = t.unicodeScalars.first, CharacterSet.uppercaseLetters.contains(f) { return noNames }
        }
        let lower = tokens.map { $0.lowercased() }
        let parts = lower.flatMap(wordParts)
        // 5. deny words (before the lexicon, so each list keeps its own reason)
        for p in parts {
            if denyText.contains(p) { return noWriting }
            if denySensitive.contains(p) { return noSensitive }
            if denyNumbers.contains(p) || denyMonths.contains(p) || denyWeekdays.contains(p) { return noNames }
        }
        if containsPlace(lower) { return noNames }
        // 4. lexicon
        for p in parts where !CardLexicon.contains(p) { return plainWords }
        // 6. NLTagger names
        if !nameTokens(scene).isEmpty { return noNames }
        // 7. rehydrated values and fresh detector findings
        let ls = scene.lowercased()
        for o in originals where o.count >= 2 && ls.contains(o.lowercased()) { return noNames }
        if !RegexDetector().detectSync(scene).isEmpty { return noNames }
        // 8a. name words of the moment
        if containsMomentName(lower, moment: moment) { return noNames }
        // 8b. a copied 3-word sequence with at least 2 non-stopwords
        if copiesTrigram(scene: lower.flatMap(wordParts), moment: moment) { return noQuote }
        return nil
    }

    // MARK: title (local only)

    public static func checkTitle(_ raw: String, language: String, moment: String, originals: [String]) -> String? {
        let title = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasHan = title.unicodeScalars.contains(where: isHan)
        let isZh = language.hasPrefix("zh")
        if hasHan != isZh { return titleLanguage }
        if isZh {
            let scalars = Array(title.unicodeScalars)
            guard (2...6).contains(scalars.count), scalars.allSatisfy(isHan) else { return titleChinese }
        } else {
            let ws = title.split(separator: " ").map(String.init)
            guard (2...4).contains(ws.count), title.count <= 16,
                  title.unicodeScalars.allSatisfy({ CharacterSet.letters.contains($0) && $0.isASCII || $0 == " " || $0 == "'" || $0 == "-" }),
                  !title.contains(where: \.isNumber) else { return titleEnglish }
            let lw = ws.flatMap { wordParts($0.lowercased()) }
            if lw.contains(where: { denyNumbers.contains($0) }) { return titleEnglish }
            if lw.contains(where: { denyMonths.contains($0) || denyWeekdays.contains($0) }) || containsPlace(ws.map { $0.lowercased() }) { return titleNames }
            if containsMomentName(ws.map { $0.lowercased() }, moment: moment) { return titleNames }
        }
        let lt = title.lowercased()
        for o in originals where o.count >= 2 && lt.contains(o.lowercased()) { return titleNames }
        if isZh {
            // Chinese: a name of the moment (NLTagger, CJK) copied into the title.
            for n in nameTokens(moment) where n.unicodeScalars.contains(where: isHan) && title.contains(n) { return titleNames }
        }
        return nil
    }

    // MARK: lists (rule 5)

    public static let denyText: Set<String> = Set("text texts letter letters word words writing written handwriting sign signs signage logo logos label labels caption captions poster posters banner banners headline newspaper number numbers digit digits brand brands name names map maps flag flags portrait face faces selfie photo photos photograph screenshot screen screens document documents receipt ticket passport card cards note notes".split(separator: " ").map(String.init))
    /// Number words. `two` is left out: the spec's own must-accept case is "two chairs by an open window" (doc 31 6.1), and a pair of
    /// things identifies nothing; recorded in requests.md. `one` stays (a scene says "a cup", not "one cup").
    public static let denyNumbers: Set<String> = Set("zero one three four five six seven eight nine ten eleven twelve thirteen fourteen fifteen sixteen seventeen eighteen nineteen twenty thirty forty fifty sixty seventy eighty ninety hundred hundreds thousand thousands million billion dozen".split(separator: " ").map(String.init))
    /// Month names except `may` and `march` (common verbs; the prompt still forbids months).
    public static let denyMonths: Set<String> = ["january", "february", "april", "june", "july", "august", "september", "october", "november", "december"]
    public static let denyWeekdays: Set<String> = ["monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday"]
    public static let denySensitive: Set<String> = Set("hospital clinic doctor doctors nurse medicine medicines pill pills syringe needle wheelchair ambulance bandage surgery funeral grave graves coffin cemetery bank banks coin coins money cash wallet invoice bill bills court courtroom lawyer judge police handcuffs prison jail".split(separator: " ").map(String.init))

    /// About 150 English function words (rule 8b): a copied sequence only counts when 2 of its 3 words are not in here.
    public static let stopwords: Set<String> = Set("""
    a about above after again against all almost along already also although always am among an and another any anyone anything are around as at \
    be because been before being below beside besides between both but by can could did do does doing done down during each either else enough even \
    ever every few for from further get gets getting go goes going got had has have having he her here hers herself him himself his how however i if \
    in into is it its itself just later least less let like many may me might mine more most much must my myself near neither never next no nor not \
    now of off often on once one only onto or other others our ours ourselves out over own perhaps quite rather really same she should since so some \
    something soon still such than that the their theirs them themselves then there these they this those though through to today together tomorrow \
    too toward towards under until up upon us very was we well were what when where whether which while who whom whose why will with within without \
    would yet you your yours yourself yourselves
    """.split(whereSeparator: { $0 == " " || $0 == "\n" }).map(String.init))

    /// Everyday nouns that are also a time-zone city or a region (Pacific/Wake, America/North_Dakota/Center, ...): not treated as places.
    static let placeExceptions: Set<String> = ["wake", "center", "resolute", "reunion", "oral", "canary"]

    /// English names of the ISO regions (two-letter codes), lowercased, as word arrays (multi-word names match as phrases).
    public static let regionNames: [[String]] = {
        let en = Locale(identifier: "en_US")
        var out: Set<[String]> = []
        for r in Locale.Region.isoRegions where r.identifier.count == 2 && r.identifier.allSatisfy(\.isLetter) {
            guard let n = en.localizedString(forRegionCode: r.identifier) else { continue }
            let ws = words(n.lowercased().map { $0.isLetter ? $0 : " " }.reduce(into: "") { $0.append($1) })
            if !ws.isEmpty { out.insert(ws) }
        }
        return Array(out)
    }()

    /// City names: the last component of the known time-zone identifiers (`_` -> space), lowercased. `Locale.Region` has no city list.
    public static let cityNames: [[String]] = {
        let continents: Set<String> = ["Africa", "America", "Antarctica", "Arctic", "Asia", "Atlantic", "Australia", "Europe", "Indian", "Pacific"]
        var out: Set<[String]> = []
        for id in TimeZone.knownTimeZoneIdentifiers {
            let comps = id.split(separator: "/")
            guard comps.count >= 2, continents.contains(String(comps[0])), let last = comps.last else { continue }
            let ws = words(last.replacingOccurrences(of: "_", with: " ").lowercased().map { $0.isLetter ? $0 : " " }.reduce(into: "") { $0.append($1) })
            if !ws.isEmpty { out.insert(ws) }
        }
        return Array(out)
    }()

    // MARK: helpers

    static let allowedScalars: CharacterSet = {
        var s = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ")
        s.insert(charactersIn: " ,.'-")
        return s
    }()

    /// Words of a scene: split on spaces, commas and periods.
    static func words(_ s: String) -> [String] {
        s.split(whereSeparator: { $0 == " " || $0 == "," || $0 == "." || $0 == "\n" || $0 == "\t" }).map(String.init).filter { !$0.isEmpty }
    }

    /// A lowercased word with its possessive `'s` (or trailing `'`) stripped, split on hyphens.
    static func wordParts(_ w: String) -> [String] {
        var x = w
        if x.hasSuffix("'s") { x.removeLast(2) } else if x.hasSuffix("'") { x.removeLast() }
        while x.hasPrefix("'") { x.removeFirst() }
        return x.split(separator: "-").map(String.init).filter { !$0.isEmpty }
    }

    static func isHan(_ u: Unicode.Scalar) -> Bool {
        switch u.value {
        case 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xF900...0xFAFF, 0x20000...0x2EBEF: true
        default: false
        }
    }

    /// Any region or city name, as a whole word or phrase, in the lowercased words.
    static func containsPlace(_ lower: [String]) -> Bool {
        let ws = lower.flatMap(wordParts)
        guard !ws.isEmpty else { return false }
        for names in [regionNames, cityNames] {
            for n in names {
                if n.count == 1, placeExceptions.contains(n[0]) { continue }
                if n.count <= ws.count, (0...(ws.count - n.count)).contains(where: { Array(ws[$0..<($0 + n.count)]) == n }) { return true }
            }
        }
        return false
    }

    /// `NLTagger(.nameType)` person, place and organisation tokens.
    static func nameTokens(_ text: String) -> [String] {
        guard !text.isEmpty else { return [] }
        let tagger = NLTagger(tagSchemes: [.nameType])
        tagger.string = text
        var out: [String] = []
        tagger.enumerateTags(in: text.startIndex..<text.endIndex, unit: .word, scheme: .nameType,
                             options: [.omitPunctuation, .omitWhitespace, .joinNames]) { tag, range in
            if let tag, tag == .personalName || tag == .placeName || tag == .organizationName { out.append(String(text[range])) }
            return true
        }
        return out
    }

    /// Rule 8a: words capitalised mid-sentence in the moment's Latin text, plus its NLTagger names (Latin, and CJK by their pinyin).
    static func momentNames(_ moment: String) -> Set<String> {
        var out: Set<String> = []
        // Capitalised mid-sentence: not the first word of a sentence, not "I".
        for sentence in moment.split(whereSeparator: { ".!?。！？\n".contains($0) }) {
            let ws = sentence.split(whereSeparator: { !($0.isLetter && $0.isASCII) && $0 != "'" }).map(String.init)
            for w in ws.dropFirst() where w != "I" {
                if let f = w.unicodeScalars.first, CharacterSet.uppercaseLetters.contains(f) {
                    out.formUnion(wordParts(w.lowercased()))
                }
            }
        }
        for n in nameTokens(moment) {
            let latin = (n.applyingTransform(.toLatin, reverse: false) ?? n).applyingTransform(.stripDiacritics, reverse: false) ?? n
            let ws = latin.lowercased().split(whereSeparator: { !$0.isLetter }).map(String.init)
            if n.unicodeScalars.contains(where: isHan) {
                let joined = ws.joined()
                if joined.count >= 3 { out.insert(joined) }
            } else {
                out.formUnion(ws.filter { $0.count >= 2 })
            }
        }
        return out.subtracting(stopwords)
    }

    static func containsMomentName(_ lower: [String], moment: String) -> Bool {
        let names = momentNames(moment)
        guard !names.isEmpty else { return false }
        let ws = lower.flatMap(wordParts)
        if ws.contains(where: names.contains) { return true }
        // Pinyin written as two words ("xiao ming") still matches the joined form.
        for i in 0..<max(0, ws.count - 1) where names.contains(ws[i] + ws[i + 1]) { return true }
        return false
    }

    /// Rule 8b.
    static func copiesTrigram(scene: [String], moment: String) -> Bool {
        let m = moment.lowercased().split(whereSeparator: { !($0.isLetter && $0.isASCII) && $0 != "'" }).flatMap { wordParts(String($0)) }
        guard m.count >= 3, scene.count >= 3 else { return false }
        var grams: Set<[String]> = []
        for i in 0...(m.count - 3) {
            let g = Array(m[i..<(i + 3)])
            if g.filter({ !stopwords.contains($0) }).count >= 2 { grams.insert(g) }
        }
        guard !grams.isEmpty else { return false }
        for i in 0...(scene.count - 3) where grams.contains(Array(scene[i..<(i + 3)])) { return true }
        return false
    }
}
