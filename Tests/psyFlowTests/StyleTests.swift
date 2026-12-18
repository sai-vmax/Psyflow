import XCTest
@testable import psyFlow

// MARK: - StyleEngine

final class StyleEngineTests: XCTestCase {
    private let casual = StyleEngine.rules(preset: .casual, card: nil)
    private let prose = StyleEngine.rules(preset: .prose, card: nil)

    func testCasualDropsTrailingPeriodOnShortMessage() {
        XCTAssertEqual(StyleEngine.apply("Sounds good.", rules: casual), "Sounds good")
    }
    func testKeepsQuestionAndExclamation() {
        XCTAssertEqual(StyleEngine.apply("You coming?", rules: casual), "You coming?")
        XCTAssertEqual(StyleEngine.apply("Let's go!", rules: casual), "Let's go!")
    }
    func testKeepsEllipsis() {
        XCTAssertEqual(StyleEngine.apply("Well...", rules: casual), "Well...")
    }
    func testKeepsPeriodOnLongMessage() {
        let long = "This is a much longer message that has quite a few more words than the limit allows here."
        XCTAssertEqual(StyleEngine.apply(long, rules: casual), long)
    }
    func testKeepsPeriodOnMultiSentence() {
        let two = "Sounds good. See you then."
        XCTAssertEqual(StyleEngine.apply(two, rules: casual), two)
    }
    func testKeepsMultiLine() {
        let ml = "Hi John,\n\nSee you then."
        XCTAssertEqual(StyleEngine.apply(ml, rules: casual), ml)
    }
    func testProseEnsuresTerminalPunctuation() {
        XCTAssertEqual(StyleEngine.apply("the quarterly numbers look strong", rules: prose),
                       "The quarterly numbers look strong.")   // + first-letter capitalization
    }
    func testProseDoesNotDoublePunctuate() {
        XCTAssertEqual(StyleEngine.apply("Strong quarter.", rules: prose), "Strong quarter.")
        XCTAssertEqual(StyleEngine.apply("Really?", rules: prose), "Really?")
    }
    func testEmailRulesAreNoOp() {
        let r = StyleEngine.rules(preset: .email, card: nil)
        XCTAssertEqual(StyleEngine.apply("Sounds good.", rules: r), "Sounds good.")
    }
    func testAutoAndVerbatimDropTrailingPeriodOnShortMessage() {
        // .auto and .verbatim both trim the trailing period on short one-liners.
        for preset in [StylePreset.auto, .verbatim] {
            let r = StyleEngine.rules(preset: preset, card: nil)
            XCTAssertEqual(StyleEngine.apply("Sounds good.", rules: r), "Sounds good", "\(preset)")
            XCTAssertEqual(StyleEngine.apply("You coming?", rules: r), "You coming?", "\(preset)")     // ? kept
            XCTAssertEqual(StyleEngine.apply("See you at 5 p.m.", rules: r), "See you at 5 p.m.", "\(preset)") // abbrev kept
            // Over 10 words the period stays.
            let long = "This one has definitely got more than ten words in it here."
            XCTAssertEqual(StyleEngine.apply(long, rules: r), long, "\(preset)")
        }
    }
    func testEmptyTextUntouched() {
        XCTAssertEqual(StyleEngine.apply("", rules: prose), "")
    }

    // MARK: First-letter capitalization (always on)

    func testCapitalizesFirstWordAlways() {
        XCTAssertEqual(StyleEngine.apply("do we just leave it up?", rules: casual), "Do we just leave it up?")
        XCTAssertEqual(StyleEngine.apply("i trust your judgment", rules: casual), "I trust your judgment")
    }
    func testCapitalizeStartLeavesAlreadyCapitalUntouched() {
        XCTAssertEqual(StyleEngine.apply("Sounds good", rules: casual), "Sounds good")
        XCTAssertEqual(StyleEngine.apply("USA all the way.", rules: prose), "USA all the way.")   // acronym lead
    }
    func testCapitalizeStartRespectsLowercaseDictionaryTerms() {
        // Dictionary terms that start lowercase keep their casing.
        XCTAssertEqual(StyleEngine.apply("iPhone is here", rules: prose, vocabulary: ["iPhone"]),
                       "iPhone is here.")
        XCTAssertEqual(StyleEngine.apply("psyflow shipped", rules: prose, vocabulary: ["psyflow"]),
                       "psyflow shipped.")
    }
    func testCapitalizeStartSkipsLeadingPunctuation() {
        XCTAssertEqual(StyleEngine.capitalizingStart("\"hey there", vocabulary: []), "\"Hey there")
        XCTAssertEqual(StyleEngine.capitalizingStart("42 apples", vocabulary: []), "42 apples")   // no letter lead
        XCTAssertEqual(StyleEngine.capitalizingStart("", vocabulary: []), "")
    }

    // MARK: Regressions

    func testKeepsAbbreviationPeriods() {
        XCTAssertEqual(StyleEngine.apply("See you at 5 p.m.", rules: casual), "See you at 5 p.m.")
        XCTAssertEqual(StyleEngine.apply("Send it to J.", rules: casual), "Send it to J.")
    }
    func testBarePeriodNotEmptied() {
        XCTAssertEqual(StyleEngine.apply(".", rules: casual), ".")
    }
    func testDecimalEndingsConservativelyKept() {
        XCTAssertEqual(StyleEngine.apply("It costs 3.50.", rules: casual), "It costs 3.50.",
                       "final token contains '.' → treated as abbreviation-like, kept (conservative)")
    }
    func testProseNeverAppendsToMultiLine() {
        let letter = "Hi team,\n\nDraft attached.\n\nBest,\nSia"
        XCTAssertEqual(StyleEngine.apply(letter, rules: prose), letter)
    }
    func testPromptModeInfersEmptyRegister() {
        XCTAssertEqual(StyleEngine.inferred(apps: [], sites: ["docs.google.com"], hasPrompt: true,
                                            autocapitalize: true), .email,
                       "a mode with an LLM prompt owns its formatting — empty register")
    }

}

// MARK: - Preset resolution

final class StylePresetInferenceTests: XCTestCase {
    private func mode(key: String, apps: [String] = [], sites: [String] = [],
                      style: String = "auto", autocap: Bool = true) -> Mode {
        var m = Mode(key: key, name: key)
        m.activationApps = apps; m.activationSites = sites; m.style = style; m.autocapitalizeInsert = autocap
        return m
    }

    func testExplicitStyleWins() {
        XCTAssertEqual(StyleEngine.preset(for: mode(key: "x", apps: ["com.apple.MobileSMS"], style: "prose")), .prose)
    }
    func testInfersCasualFromMessagingApps() {
        XCTAssertEqual(StyleEngine.preset(for: mode(key: "m", apps: ["com.apple.MobileSMS"])), .casual)
        XCTAssertEqual(StyleEngine.preset(for: mode(key: "w", sites: ["web.whatsapp.com"])), .casual)
    }
    func testInfersTeamChatFromSlack() {
        XCTAssertEqual(StyleEngine.preset(for: mode(key: "s", apps: ["com.tinyspeck.slackmacgap"])), .teamChat)
        XCTAssertEqual(StyleEngine.preset(for: mode(key: "s2", sites: ["app.slack.com"])), .teamChat)
    }
    func testInfersEmail() {
        XCTAssertEqual(StyleEngine.preset(for: mode(key: "e", apps: ["com.apple.mail"])), .email)
        XCTAssertEqual(StyleEngine.preset(for: mode(key: "g", sites: ["mail.google.com"])), .email)
    }
    func testInfersProseFromDocApps() {
        XCTAssertEqual(StyleEngine.preset(for: mode(key: "d", apps: ["com.microsoft.Word"])), .prose)
        XCTAssertEqual(StyleEngine.preset(for: mode(key: "gd", sites: ["docs.google.com"])), .prose)
    }
    func testInfersVerbatimFromCodeAppsOrNoAutocap() {
        XCTAssertEqual(StyleEngine.preset(for: mode(key: "c", apps: ["com.microsoft.VSCode"])), .verbatim)
        XCTAssertEqual(StyleEngine.preset(for: mode(key: "t", autocap: false)), .verbatim)
    }
    func testNoSignalsStaysAuto() {
        XCTAssertEqual(StyleEngine.preset(for: mode(key: "n")), .auto)
    }
}

// MARK: - StyleLearner

final class StyleLearnerTests: XCTestCase {
    private func rec(_ text: String, mode: String = "imessage", minutesAgo: Double = 0) -> DictationRecord {
        DictationRecord(timestamp: Date().addingTimeInterval(-minutesAgo * 60), appBundleID: nil,
                        appName: nil, modeKey: mode, words: text.split(separator: " ").count,
                        characters: text.count, audioSeconds: 2, processingSeconds: 0.1, text: text)
    }

    func testBelowMinSamplesProducesNoCard() {
        let cards = StyleLearner.learn(from: (0..<5).map { _ in rec("hey what's up") })
        XCTAssertNil(cards["imessage"])
    }

    func testMetricsAndCardShape() {
        var recs: [DictationRecord] = []
        recs += (0..<6).map { i in rec("hey are we still on for tonight", minutesAgo: Double(20 - i)) }
        recs += (0..<4).map { i in rec("sounds good.", minutesAgo: Double(10 - i)) }
        let cards = StyleLearner.learn(from: recs)
        let c = try! XCTUnwrap(cards["imessage"])
        XCTAssertEqual(c.sampleCount, 10)
        XCTAssertEqual(c.lowercaseStartRate, 1.0, accuracy: 0.01)     // all start lowercase
        XCTAssertEqual(c.trailingPeriodRate, 0.4, accuracy: 0.01)     // 4 of 10 short one-liners end "."
        XCTAssertTrue(c.commonOpeners.contains("hey"))                // 6/10 ≥ threshold
        XCTAssertFalse(c.commonOpeners.contains("sounds") && c.commonOpeners.count > 3)
    }

    func testContextsLearnedSeparately() {
        var recs: [DictationRecord] = []
        recs += (0..<8).map { _ in rec("yo did you see the game", mode: "imessage") }
        recs += (0..<8).map { _ in rec("The deployment finished without incident and metrics look stable.", mode: "slack") }
        let cards = StyleLearner.learn(from: recs)
        XCTAssertNotNil(cards["imessage"]); XCTAssertNotNil(cards["slack"])
        XCTAssertGreaterThan(cards["slack"]!.avgWords, cards["imessage"]!.avgWords)
    }

    func testExamplesAreMidLengthDedupedAndCapped() {
        var recs: [DictationRecord] = []
        recs.append(rec("hi", minutesAgo: 100))                             // too short → excluded
        recs += (0..<10).map { i in rec("let me know when you land and we can grab food later \(i)", minutesAgo: Double(50 - i)) }
        recs += (0..<3).map { _ in rec("same message repeated for dedupe check okay", minutesAgo: 1) }
        let c = try! XCTUnwrap(StyleLearner.learn(from: recs)["imessage"])
        XCTAssertLessThanOrEqual(c.examples.count, StyleLearner.maxExamples)
        XCTAssertFalse(c.examples.contains("hi"))
        XCTAssertEqual(c.examples.filter { $0.contains("same message repeated") }.count, 1, "deduped")
        XCTAssertEqual(c.examples.first, "same message repeated for dedupe check okay", "most recent first")
    }

    func testOpenersExcludeGrammaticalStarters() {
        let recs = (0..<10).map { _ in rec("the meeting moved to three") }
        let c = try! XCTUnwrap(StyleLearner.learn(from: recs)["imessage"])
        XCTAssertFalse(c.commonOpeners.contains("the"))
    }

    func testOpenersStoplistCatchesCurlyApostrophe() {
        let recs = (0..<10).map { _ in rec("Let’s grab lunch tomorrow at noon") }
        let c = try! XCTUnwrap(StyleLearner.learn(from: recs)["imessage"])
        XCTAssertTrue(c.commonOpeners.isEmpty, "curly-apostrophe let’s must hit the let's stopword")
    }

    func testExampleCapCutsAtWordBoundary() {
        let long = (1...40).map { "word\($0)" }.joined(separator: " ")   // > 220 chars, 40 words
        let recs = (0..<10).map { _ in rec(long) }
        let c = try! XCTUnwrap(StyleLearner.learn(from: recs)["imessage"])
        let ex = try! XCTUnwrap(c.examples.first)
        XCTAssertLessThanOrEqual(ex.count, StyleLearner.exampleCharCap)
        XCTAssertFalse(ex.hasSuffix(" "))
        // Every token must be a complete "wordN", so the cut landed between words.
        XCTAssertTrue(ex.split(separator: " ").allSatisfy { $0.hasPrefix("word") && Int($0.dropFirst(4)) != nil },
                      "cap must land on a word boundary; got tail: …\(ex.suffix(12))")
    }
}

// MARK: - StyleCardStore

final class StyleCardStoreTests: XCTestCase {
    private func tempURL() -> URL {
        URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("psyflow_style_\(UUID().uuidString).json")
    }
    private func sampleCard(_ key: String, samples: Int = 20) -> StyleCard {
        StyleCard(contextKey: key, sampleCount: samples, totalWords: 200, avgWords: 10,
                  trailingPeriodRate: 0.5, lowercaseStartRate: 0, exclamationRate: 0, questionRate: 0,
                  commonOpeners: [], examples: ["example one two three four five"], builtAt: Date())
    }

    func testMilestoneMath() {
        // First build: needs ≥ 500 words.
        XCTAssertFalse(StyleCardStore.rebuildDue(totalWords: 400, wordsAtLastBuild: 0, hasBuilt: false, enabled: true))
        XCTAssertTrue(StyleCardStore.rebuildDue(totalWords: 600, wordsAtLastBuild: 0, hasBuilt: false, enabled: true))
        // Rebuild only when crossing a 5k boundary.
        XCTAssertFalse(StyleCardStore.rebuildDue(totalWords: 4_900, wordsAtLastBuild: 600, hasBuilt: true, enabled: true))
        XCTAssertTrue(StyleCardStore.rebuildDue(totalWords: 5_100, wordsAtLastBuild: 4_900, hasBuilt: true, enabled: true))
        XCTAssertFalse(StyleCardStore.rebuildDue(totalWords: 5_900, wordsAtLastBuild: 5_100, hasBuilt: true, enabled: true))
        XCTAssertTrue(StyleCardStore.rebuildDue(totalWords: 10_001, wordsAtLastBuild: 9_900, hasBuilt: true, enabled: true))
        // Disabled never rebuilds.
        XCTAssertFalse(StyleCardStore.rebuildDue(totalWords: 50_000, wordsAtLastBuild: 0, hasBuilt: false, enabled: false))
    }

    func testCommitPersistsAcrossReload() {
        let url = tempURL(); defer { try? FileManager.default.removeItem(at: url) }
        let s1 = StyleCardStore(fileURL: url)
        s1.commit(cards: ["imessage": sampleCard("imessage")], totalWords: 5_200)
        let s2 = StyleCardStore(fileURL: url)
        XCTAssertEqual(s2.wordsAtLastBuild, 5_200)
        XCTAssertNotNil(s2.builtAt)
        XCTAssertEqual(s2.card(for: "imessage")?.examples.first, "example one two three four five")
    }

    func testCommitIsMonotonic() {
        let url = tempURL(); defer { try? FileManager.default.removeItem(at: url) }
        let s = StyleCardStore(fileURL: url)
        s.commit(cards: ["a": sampleCard("a")], totalWords: 5_000)
        s.commit(cards: [:], totalWords: 4_000)   // older snapshot is dropped
        XCTAssertEqual(s.wordsAtLastBuild, 5_000)
        XCTAssertNotNil(s.card(for: "a"), "stale commit must not clobber newer cards")
    }

    func testCardThresholdEnforced() {
        let url = tempURL(); defer { try? FileManager.default.removeItem(at: url) }
        let s = StyleCardStore(fileURL: url)
        s.commit(cards: ["thin": sampleCard("thin", samples: 3)], totalWords: 1_000)
        XCTAssertNil(s.card(for: "thin"), "below minSamples → treated as no card")
        XCTAssertNil(s.card(for: "missing"))
    }

    func testStatusStrings() {
        let url = tempURL(); defer { try? FileManager.default.removeItem(at: url) }
        let s = StyleCardStore(fileURL: url)
        XCTAssertEqual(s.summaryText, "", "no summary before first build")
        XCTAssertTrue(s.progressText(totalWords: 200).contains("500"))
        s.commit(cards: ["imessage": sampleCard("imessage")], totalWords: 5_200)
        XCTAssertTrue(s.summaryText.contains("5,200"))
        XCTAssertTrue(s.progressText(totalWords: 5_300).contains("10,000"))
    }
}

// MARK: - Mode style fields

final class ModeStyleFieldTests: XCTestCase {
    func testOldJSONDefaultsToAutoAndNoAITone() {
        let m = try! JSONDecoder().decode(Mode.self, from: Data(#"{"key":"k","name":"Old"}"#.utf8))
        XCTAssertEqual(m.style, "auto")
        XCTAssertFalse(m.aiTone)
    }
    func testStyleRoundTrips() {
        var m = Mode(key: "rt", name: "RT"); m.style = "casual"; m.aiTone = true
        let d = try! JSONDecoder().decode(Mode.self, from: try! JSONEncoder().encode(m))
        XCTAssertEqual(d.style, "casual")
        XCTAssertTrue(d.aiTone)
    }
}

/// Chat registers capitalize "I" and sentence starts after the LLM pass.
final class ChatSentenceCaseTests: XCTestCase {
    private func casual(_ s: String, vocab: [String] = []) -> String {
        StyleEngine.apply(s, rules: StyleEngine.rules(preset: .casual, card: nil), vocabulary: vocab)
    }

    func testPronounIAlwaysCapital() {
        XCTAssertEqual(casual("Bro, all i'm reading is the reviews. i wouldn't know"),
                       "Bro, all I'm reading is the reviews. I wouldn't know")
        XCTAssertEqual(casual("when i say it, i'll know and i've seen it"), "When I say it, I'll know and I've seen it")
        XCTAssertEqual(casual("buy an iPhone, i.e. the new one"), "Buy an iPhone, i.e. the new one")
    }

    func testSentenceStartsCapitalized() {
        XCTAssertEqual(casual("Works just as well? like, for example"), "Works just as well? Like, for example")
        XCTAssertEqual(casual("ok. so. yeah"), "Ok. So. Yeah")
        XCTAssertEqual(casual("It costs $3.50. then we go"), "It costs $3.50. Then we go")
        XCTAssertEqual(casual("bring snacks, e.g. chips"), "Bring snacks, e.g. chips")
        XCTAssertEqual(casual("ask J. smith"), "Ask J. smith")
        XCTAssertEqual(casual("we use it daily. psyflow rocks", vocab: ["psyflow"]), "We use it daily. psyflow rocks")
    }

    func testWeekdaysAndMonthsCapitalized() {
        XCTAssertEqual(casual("Can we meet monday at 9:30 PM?"), "Can we meet Monday at 9:30 PM?")
        XCTAssertEqual(casual("back in january or june"), "Back in January or June")
        XCTAssertEqual(casual("we may march in august"), "We may march in august")
    }

    func testVerbatimCodeRegisterUntouched() {
        let r = StyleEngine.rules(preset: .verbatim, card: nil)
        XCTAssertEqual(StyleEngine.apply("Run it. then i check", rules: r), "Run it. then i check")
    }
}
