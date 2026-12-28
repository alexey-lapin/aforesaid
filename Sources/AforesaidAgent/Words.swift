import Foundation
import NaturalLanguage

/// Turns words into what is compared when searching. "Встречами" and "встреча" both become "встреча".
struct Words {
    private let tagger = NLTagger(tagSchemes: [.lemma])
    private var known: [String: String?] = [:]

    /// macOS brings English, but may have to fetch Russian first. Without it, only words that begin alike are found.
    /// Stays the same until the app ends, so that the index and a search for it agree.
    static let hasRussian = NLTagger.availableTagSchemes(for: .word, language: .russian).contains(.lemma)
    /// macOS does it when it likes. Counts from the next start of the app.
    static func askForRussian() {
        guard !hasRussian else { return }
        NLTagger.requestAssets(for: .russian, tagScheme: .lemma) { @Sendable result, _ in
            Log.transcripts.info("Russian word forms: \(result.rawValue)")
        }
    }

    /// Lower case, and without the difference between е and ё, which people write as they like.
    static func plain(_ text: String) -> String { text.lowercased().replacingOccurrences(of: "ё", with: "е") }

    static func split(_ text: String) -> [Range<String.Index>] {
        var out: [Range<String.Index>] = [], start: String.Index?
        for i in text.indices {
            let isWord = text[i].isLetter || text[i].isNumber
            if isWord, start == nil { start = i }
            if !isWord, let from = start {
                out.append(from..<i)
                start = nil
            }
        }
        if let start { out.append(start..<text.endIndex) }
        return out
    }

    /// The dictionary form, nil if macOS does not know the word. Each word is looked at alone, so that a text and a search for a single word
    /// come to the same answer.
    mutating func base(_ word: String) -> String? {
        let word = word.lowercased()
        if let found = known[word] { return found }
        if known.count > 200_000 { known = [:] }
        let isRussian = word.unicodeScalars.contains { (0x400...0x52F).contains($0.value) }
        if isRussian, !Self.hasRussian { return nil }
        tagger.string = word
        tagger.setLanguage(isRussian ? .russian : .english, range: word.startIndex..<word.endIndex)
        let base = tagger.tag(at: word.startIndex, unit: .word, scheme: .lemma).0.map { Self.plain($0.rawValue) }
        known[word] = .some(base)
        return base
    }

    /// Every word as it is and in its dictionary form.
    mutating func forms(_ text: String) -> String {
        Self.split(text).map { range in
            let word = String(text[range]), plain = Self.plain(word), base = base(word)
            return base == nil || base == plain ? plain : "\(plain) \(base!)"
        }.joined(separator: " ")
    }
}

/// One word that somebody looks for.
struct Wanted {
    /// Whole words that count.
    var forms: Set<String>
    /// Also inside a longer word. Nil if it is too short for that.
    var part: String?

    init(_ word: String, _ words: inout Words) {
        let plain = Words.plain(word), base = words.base(word)
        forms = [plain, base ?? plain]
        // Of a word that macOS does not know, such as "деплой", the ending may be another one: "задеплоили".
        let part = base == nil && plain.count >= 5 && plain.allSatisfy(\.isLetter) ? String(plain.dropLast()) : plain
        self.part = part.count >= 3 ? part : nil
    }

    func fits(_ word: String, _ words: inout Words) -> Bool {
        let plain = Words.plain(word)
        return forms.contains(plain) || words.base(word).map(forms.contains) ?? false || part.map(plain.contains) ?? false
    }
}
