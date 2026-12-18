import Foundation

/// Suggests dictionary terms from past dictations: recurring capitalized words and internal-caps
/// words (e.g. "GitHub") that aren't in the dictionary yet.
enum DictionarySuggester {
    /// Common words that are rarely worth a dictionary entry. Lowercase for case-insensitive matching.
    private static let stop: Set<String> = [
        "the","a","an","and","but","or","so","then","this","that","these","those","there","here",
        "i","i'm","i'll","i've","i'd","you","he","she","we","they","it","me","my","your","our",
        "yes","no","ok","okay","hi","hey","hello","thanks","thank","please","sure","well","oh",
        "monday","tuesday","wednesday","thursday","friday","saturday","sunday",
        "january","february","march","april","may","june","july","august","september","october",
        "november","december","today","tomorrow","yesterday","when","what","who","why","how","where",
        "can","could","would","should","will","just","let","let's","also","now","also","is","are",
    ]

    /// Up to `limit` candidates, best first. A token must be capitalized, new, and not a common word,
    /// and must either recur or have an internal capital.
    static func candidates(from records: [DictationRecord], existing: [String], limit: Int = 8) -> [String] {
        let have = Set(existing.map { $0.lowercased() })
        var score: [String: Int] = [:]          // lowercased key → relevance score
        var spelling: [String: String] = [:]    // lowercased key → first-seen spelling

        for r in records {
            guard let text = r.text, !text.isEmpty else { continue }
            let tokens = text.split { !($0.isLetter || $0.isNumber) }.map(String.init)
            for tok in tokens where tok.count >= 2 {
                guard let first = tok.first else { continue }
                let hasInternalCap = tok.dropFirst().contains { $0.isUppercase }
                guard first.isUppercase || hasInternalCap else { continue }
                let low = tok.lowercased()
                if have.contains(low) || stop.contains(low) { continue }
                guard tok.first(where: { $0.isLetter }) != nil else { continue }   // skip number-only tokens
                // An internal capital is a strong signal; otherwise rely on recurrence.
                score[low, default: 0] += hasInternalCap ? 3 : 1
                if spelling[low] == nil { spelling[low] = tok }
            }
        }
        // Score >= 2 means an internal capital or a repeat; rank by score, then alphabetically.
        let ranked = score.filter { $0.value >= 2 }
            .sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
        return ranked.prefix(limit).compactMap { spelling[$0.key] }
    }
}
