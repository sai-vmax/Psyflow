import Foundation

/// Learned style cards and their rebuild schedule, saved to
/// `~/Library/Application Support/psyFlow/stylecards.json`.
///
/// The first build happens after `firstBuildMinWords` total words, then again at each
/// `milestoneWords` boundary. Rebuilds run off-main; the store itself is main-thread only.
final class StyleCardStore {
    static let milestoneWords = 5_000
    static let firstBuildMinWords = 500
    static var defaultURL: URL { ModeStore.supportDir.appendingPathComponent("stylecards.json") }

    private let fileURL: URL
    private(set) var cards: [String: StyleCard] = [:]
    private(set) var wordsAtLastBuild = 0
    private(set) var builtAt: Date?

    /// Learning on/off. When off, existing cards are kept but no longer updated.
    private static let enabledKey = "styleLearningEnabled"
    var learningEnabled: Bool { UserDefaults.standard.object(forKey: Self.enabledKey) as? Bool ?? true }
    func setLearningEnabled(_ on: Bool) {
        UserDefaults.standard.set(on, forKey: Self.enabledKey)
        Log.info("style learning → \(on)")
    }

    init(fileURL: URL = StyleCardStore.defaultURL) {
        self.fileURL = fileURL
        load()
    }

    /// The card for a context, or nil if it has too few samples.
    func card(for contextKey: String) -> StyleCard? {
        guard let c = cards[contextKey], c.sampleCount >= StyleLearner.minSamplesPerContext else { return nil }
        return c
    }

    /// True when a rebuild is due at this total word count.
    func isRebuildDue(totalWords: Int) -> Bool {
        Self.rebuildDue(totalWords: totalWords, wordsAtLastBuild: wordsAtLastBuild,
                        hasBuilt: builtAt != nil, enabled: learningEnabled)
    }

    /// Static so it can be tested without a store on disk.
    static func rebuildDue(totalWords: Int, wordsAtLastBuild: Int, hasBuilt: Bool, enabled: Bool) -> Bool {
        guard enabled, totalWords >= firstBuildMinWords else { return false }
        if !hasBuilt { return true }
        return totalWords / milestoneWords > wordsAtLastBuild / milestoneWords
    }

    /// Stores new cards and advances the milestone. A commit from an older snapshot than the stored
    /// one is dropped, in case rebuilds finish out of order.
    func commit(cards: [String: StyleCard], totalWords: Int, at date: Date = Date()) {
        guard builtAt == nil || totalWords >= wordsAtLastBuild else { return }
        self.cards = cards
        self.wordsAtLastBuild = totalWords
        self.builtAt = date
        save()
    }

    // MARK: Status strings

    /// e.g. "Learned from 12,400 words · 4 contexts · Jul 1"; empty until the first build.
    var summaryText: String {
        guard let builtAt, !cards.isEmpty else { return "" }
        let df = DateFormatter(); df.dateFormat = "MMM d"
        let contexts = cards.count
        return "Learned from \(wordsAtLastBuild.formatted()) words · \(contexts) context\(contexts == 1 ? "" : "s") · \(df.string(from: builtAt))"
    }

    /// e.g. "Next style update at 15,000 words" / "First style card at 500 words (now 220)".
    func progressText(totalWords: Int) -> String {
        guard learningEnabled else { return "Style learning is off." }
        if builtAt == nil {
            return totalWords >= Self.firstBuildMinWords
                ? "First style card builds after your next dictation."
                : "First style card at \(Self.firstBuildMinWords) words (now \(totalWords.formatted()))."
        }
        let next = (wordsAtLastBuild / Self.milestoneWords + 1) * Self.milestoneWords
        return "Next style update at \(next.formatted()) words (now \(totalWords.formatted()))."
    }

    // MARK: Persistence

    private struct Stored: Codable {
        var cards: [String: StyleCard]
        var wordsAtLastBuild: Int
        var builtAt: Date?
        var version: Int
    }

    private func load() {
        guard let data = try? Data(contentsOf: fileURL),
              let s = try? JSONDecoder.iso.decode(Stored.self, from: data) else { return }
        cards = s.cards
        wordsAtLastBuild = s.wordsAtLastBuild
        builtAt = s.builtAt
    }

    private func save() {
        let s = Stored(cards: cards, wordsAtLastBuild: wordsAtLastBuild, builtAt: builtAt, version: 1)
        // Use a fresh encoder; the shared JSONEncoder.iso must stay compact for StatsStore's JSONL.
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? enc.encode(s) else { return }
        try? FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(),
                                                 withIntermediateDirectories: true)
        try? data.write(to: fileURL, options: .atomic)
    }
}
