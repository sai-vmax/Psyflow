import XCTest
@testable import psyFlow

final class SnippetMatcherTests: XCTestCase {
    private let snips = [
        Snippet(trigger: "sign off", replacement: "Best,\nJordan Lee\nHalden Nine"),
        Snippet(trigger: "my linkedin", replacement: "https://linkedin.com/in/jordanlee", openURL: true),
        Snippet(trigger: "rewrite prompt", replacement: "Rewrite this to be more concise and professional."),
        Snippet(trigger: "intro email", replacement: "Hi,\n\nI'm Shay — I run Halden Nine. We build local-first tools.\n\nThanks,"),
    ]

    // MARK: whole-utterance

    func testWholeMatchExact() {
        XCTAssertEqual(SnippetMatcher.wholeMatch("sign off", snippets: snips)?.trigger, "sign off")
    }
    func testWholeMatchToleratesSTTPunctuationAndCase() {
        XCTAssertEqual(SnippetMatcher.wholeMatch("Sign off.", snippets: snips)?.trigger, "sign off")
        XCTAssertEqual(SnippetMatcher.wholeMatch("Sign-off!", snippets: snips)?.trigger, "sign off")
        XCTAssertEqual(SnippetMatcher.wholeMatch("My LinkedIn.", snippets: snips)?.trigger, "my linkedin")
    }
    func testWholeMatchRejectsExtraWords() {
        XCTAssertNil(SnippetMatcher.wholeMatch("please sign off now", snippets: snips))
        XCTAssertNil(SnippetMatcher.wholeMatch("sign", snippets: snips))
    }
    func testEmptyInputsSafe() {
        XCTAssertNil(SnippetMatcher.wholeMatch("", snippets: snips))
        XCTAssertNil(SnippetMatcher.wholeMatch("...", snippets: snips))
        XCTAssertNil(SnippetMatcher.wholeMatch("sign off", snippets: []))
    }

    // MARK: inline

    func testInlineExpansionMidSentence() {
        XCTAssertEqual(SnippetMatcher.expandInline("Here's my linkedin and the deck", snippets: snips),
                       "Here's https://linkedin.com/in/jordanlee and the deck")
    }
    func testInlineConsumesTerminalPeriodOnlyAtEnd() {
        XCTAssertEqual(SnippetMatcher.expandInline("Check out my linkedin.", snippets: snips),
                       "Check out https://linkedin.com/in/jordanlee")
        // mid-text punctuation after the span is preserved
        XCTAssertEqual(SnippetMatcher.expandInline("my linkedin, plus the site", snippets: snips),
                       "https://linkedin.com/in/jordanlee, plus the site")
    }
    func testInlineHyphenAndCaseTolerant() {
        XCTAssertEqual(SnippetMatcher.expandInline("use the Sign-Off here", snippets: snips),
                       "use the Best,\nJordan Lee\nHalden Nine here")
    }
    func testNoFalseSubstringMatch() {
        // "signature" contains no token match for "sign off"; "offset" must not trigger either.
        let s = "the signature offset looks wrong"
        XCTAssertEqual(SnippetMatcher.expandInline(s, snippets: snips), s)
    }
    func testMultipleTriggersInOneDictation() {
        let out = SnippetMatcher.expandInline("send my linkedin then sign off", snippets: snips)
        XCTAssertTrue(out.contains("linkedin.com/in/jordanlee") && out.contains("Jordan Lee"))
    }
    func testLongestTriggerWins() {
        let overlapping = [Snippet(trigger: "intro", replacement: "SHORT"),
                           Snippet(trigger: "intro email", replacement: "LONG")]
        XCTAssertEqual(SnippetMatcher.expandInline("send the intro email today", snippets: overlapping),
                       "send the LONG today")
    }

    // MARK: inline length gate (a trigger inside a longer dictation is speech, not a command)

    private let newChat = [Snippet(trigger: "New chat", replacement: "TEMPLATE")]

    func testTriggerInsideLongDictationIsNotExpanded() {
        let talkingAbout = "In terms of new chat, what do we have to do?"
        XCTAssertEqual(SnippetMatcher.expandInline(talkingAbout, snippets: newChat), talkingAbout)
        let dictatingTheTemplate = "Please create a prompt using this chat history and give the "
            + "relevant context to start a new chat session."
        XCTAssertEqual(SnippetMatcher.expandInline(dictatingTheTemplate, snippets: newChat),
                       dictatingTheTemplate)
    }
    func testShortUtterancesStillExpandInline() {
        XCTAssertEqual(SnippetMatcher.expandInline("okay new chat please", snippets: newChat),
                       "okay TEMPLATE please")
    }
    func testLengthGateBoundary() {
        // 5 extra tokens (the documented cap) fires; 6 does not.
        XCTAssertEqual(SnippetMatcher.expandInline("a b c d e new chat", snippets: newChat),
                       "a b c d e TEMPLATE")
        let six = "a b c d e f new chat"
        XCTAssertEqual(SnippetMatcher.expandInline(six, snippets: newChat), six)
    }
    func testNilCapDisablesTheGate() {
        // Used by the pipeline to log "trigger present but utterance too long".
        XCTAssertEqual(SnippetMatcher.expandInline("a b c d e f new chat", snippets: newChat,
                                                   maxExtraTokens: nil),
                       "a b c d e f TEMPLATE")
    }

    // MARK: open-as-link

    func testURLToOpenParsesAndAddsScheme() {
        XCTAssertEqual(SnippetMatcher.urlToOpen(snips[1])?.absoluteString, "https://linkedin.com/in/jordanlee")
        let bare = Snippet(trigger: "site", replacement: "example.com", openURL: true)
        XCTAssertEqual(SnippetMatcher.urlToOpen(bare)?.absoluteString, "https://example.com")
    }
    func testURLToOpenRejectsNonURLAndNonOpenSnippets() {
        XCTAssertNil(SnippetMatcher.urlToOpen(snips[0]), "openURL=false → never opens")
        let junk = Snippet(trigger: "x", replacement: "not a url at all", openURL: true)
        XCTAssertNil(SnippetMatcher.urlToOpen(junk))
        let script = Snippet(trigger: "y", replacement: "file:///etc/passwd", openURL: true)
        XCTAssertNil(SnippetMatcher.urlToOpen(script), "only http(s) may open")
    }
}

final class SnippetStorageTests: XCTestCase {
    private func tempURL() -> URL {
        URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("psyflow_snip_\(UUID().uuidString).json")
    }

    func testSnippetsPersistAcrossReload() {
        let url = tempURL(); defer { try? FileManager.default.removeItem(at: url) }
        let gs = GlobalSettings(fileURL: url)
        gs.addSnippet(Snippet(trigger: "sign off", replacement: "Best,\nSia", openURL: false))
        gs.addSnippet(Snippet(trigger: "my linkedin", replacement: "https://l.com/shay", openURL: true))
        let re = GlobalSettings(fileURL: url)
        XCTAssertEqual(re.snippets.count, 2)
        XCTAssertEqual(re.snippets.first?.replacement, "Best,\nSia")
        XCTAssertTrue(re.snippets.last?.openURL == true)
    }

    func testSetSnippetsDedupesAndDropsEmpties() {
        let url = tempURL(); defer { try? FileManager.default.removeItem(at: url) }
        let gs = GlobalSettings(fileURL: url)
        gs.setSnippets([
            Snippet(trigger: "Sign off", replacement: "A"),
            Snippet(trigger: "sign-off.", replacement: "B"),      // same canonical phrase → dropped
            Snippet(trigger: "  ", replacement: "C"),             // empty trigger → dropped
            Snippet(trigger: "ok", replacement: "   "),           // empty replacement → dropped
        ])
        XCTAssertEqual(gs.snippets.count, 1)
        XCTAssertEqual(gs.snippets.first?.replacement, "A")
    }

    func testRemoveByTriggerIsCanonical() {
        let url = tempURL(); defer { try? FileManager.default.removeItem(at: url) }
        let gs = GlobalSettings(fileURL: url)
        gs.addSnippet(Snippet(trigger: "sign off", replacement: "X"))
        gs.removeSnippet(trigger: "Sign-Off!")
        XCTAssertTrue(gs.snippets.isEmpty)
    }

    func testOldSettingsJSONWithoutSnippetsLoads() {
        let url = tempURL(); defer { try? FileManager.default.removeItem(at: url) }
        try? Data(#"{"vocabulary":["Shay"],"replacements":[]}"#.utf8).write(to: url)
        let gs = GlobalSettings(fileURL: url)
        XCTAssertEqual(gs.vocabulary, ["Shay"])
        XCTAssertTrue(gs.snippets.isEmpty, "missing key defaults to empty, no re-seed")
    }
}

final class SnippetReviewFixTests: XCTestCase {
    func testEmptyReplacementNeverWholeMatches() {
        let broken = [Snippet(trigger: "sign off", replacement: "")]   // hand-edited settings.json
        XCTAssertNil(SnippetMatcher.wholeMatch("sign off", snippets: broken),
                     "an empty expansion must not swallow the dictation")
    }
    func testAddSnippetUpdatesExistingTrigger() {
        let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("snipfix_\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let gs = GlobalSettings(fileURL: url)
        gs.addSnippet(Snippet(trigger: "sign off", replacement: "Best, Shay"))
        gs.addSnippet(Snippet(trigger: "Sign off", replacement: "Regards, Shay"))   // update, last wins
        XCTAssertEqual(gs.snippets.count, 1)
        XCTAssertEqual(gs.snippets.first?.replacement, "Regards, Shay")
    }
}
