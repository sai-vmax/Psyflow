import Foundation

/// Writing habits learned for one context (one mode key, such as "imessage" or "email"). Rebuilt
/// from dictation history at word milestones. The rates refine `RegisterRules`; `examples` feed the
/// optional LLM tone pass as few-shot samples.
struct StyleCard: Codable, Equatable {
    var contextKey: String
    var sampleCount: Int
    var totalWords: Int
    var avgWords: Double
    var trailingPeriodRate: Double    // share of short one-liners ending in "." (informational)
    var lowercaseStartRate: Double    // share starting lowercase; see StyleEngine
    var exclamationRate: Double       // share containing "!"
    var questionRate: Double          // share containing "?"
    var commonOpeners: [String]       // frequent first words in this context ("hey", "yo")
    var examples: [String]            // recent samples for few-shot prompts
    var builtAt: Date
}

/// Builds per-context style cards from dictation history. No I/O.
enum StyleLearner {
    static let minSamplesPerContext = 8      // below this a context gets no card
    static let recentWindow = 400            // analyze at most this many recent records per context
    static let maxExamples = 5
    static let exampleWordRange = 4...45
    static let exampleCharCap = 220

    static func learn(from records: [DictationRecord], now: Date = Date()) -> [String: StyleCard] {
        var byContext: [String: [DictationRecord]] = [:]
        for r in records {
            guard r.snippet != true else { continue }   // snippet expansions aren't dictated phrasing
            guard let t = r.text?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else { continue }
            byContext[r.modeKey, default: []].append(r)
        }

        var cards: [String: StyleCard] = [:]
        for (key, all) in byContext {
            let recent = Array(all.suffix(recentWindow))
            guard recent.count >= minSamplesPerContext else { continue }
            cards[key] = card(contextKey: key, records: recent, now: now)
        }
        return cards
    }

    private static func card(contextKey: String, records: [DictationRecord], now: Date) -> StyleCard {
        let texts = records.compactMap { $0.text?.trimmingCharacters(in: .whitespacesAndNewlines) }
        let n = Double(texts.count)
        let totalWords = records.reduce(0) { $0 + $1.words }

        // Trailing periods are only measured on short one-liners, where the habit shows.
        let shortOnes = texts.filter { !$0.contains("\n") && $0.split(separator: " ").count <= 14 }
        let periodEnders = shortOnes.filter { $0.hasSuffix(".") && !$0.hasSuffix("..") }
        let trailingPeriodRate = shortOnes.isEmpty ? 0 : Double(periodEnders.count) / Double(shortOnes.count)

        let lowercaseStarts = texts.filter { $0.first?.isLowercase == true }
        let exclaimers = texts.filter { $0.contains("!") }
        let questioners = texts.filter { $0.contains("?") }

        return StyleCard(
            contextKey: contextKey,
            sampleCount: texts.count,
            totalWords: totalWords,
            avgWords: n > 0 ? Double(totalWords) / n : 0,
            trailingPeriodRate: trailingPeriodRate,
            lowercaseStartRate: n > 0 ? Double(lowercaseStarts.count) / n : 0,
            exclamationRate: n > 0 ? Double(exclaimers.count) / n : 0,
            questionRate: n > 0 ? Double(questioners.count) / n : 0,
            commonOpeners: openers(texts),
            examples: examples(texts),
            builtAt: now)
    }

    /// Up to three frequent opening words, ignoring grammatical starters like "the" or "i".
    static func openers(_ texts: [String]) -> [String] {
        let stop: Set<String> = ["i", "the", "a", "an", "and", "but", "so", "we", "it", "this",
                                 "that", "is", "are", "if", "to", "in", "on", "for", "of", "my",
                                 "your", "our", "he", "she", "they", "you", "can", "do", "did",
                                 "what", "when", "where", "how", "why", "let", "let's"]
        var counts: [String: Int] = [:]
        for t in texts {
            // Fold curly apostrophes so "Let’s" matches the "let's" stopword.
            let first = t.prefix { $0.isLetter || $0 == "'" || $0 == "’" }.lowercased()
                .replacingOccurrences(of: "’", with: "'")
            guard first.count >= 2, !stop.contains(first) else { continue }
            counts[first, default: 0] += 1
        }
        let threshold = max(3, Int(Double(texts.count) * 0.15))
        return counts.filter { $0.value >= threshold }
            .sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
            .prefix(3).map { $0.key }
    }

    /// Recent, deduplicated, mid-length samples for the tone pass, capped so prompts stay small.
    static func examples(_ texts: [String]) -> [String] {
        var seen = Set<String>()
        var out: [String] = []
        for t in texts.reversed() {   // most recent first
            let words = t.split(separator: " ").count
            guard exampleWordRange.contains(words) else { continue }
            // Cut at a word boundary; the tone model imitates examples closely, so a mid-word cut
            // would show up in its output.
            var capped = t
            if capped.count > exampleCharCap {
                let head = String(capped.prefix(exampleCharCap))
                capped = head.lastIndex(of: " ").map { String(head[..<$0]) } ?? head
            }
            let fold = capped.lowercased()
            guard seen.insert(fold).inserted else { continue }
            out.append(capped)
            if out.count == maxExamples { break }
        }
        return out
    }
}
