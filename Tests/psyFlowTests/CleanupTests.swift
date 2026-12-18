import XCTest
@testable import psyFlow

/// Fuzzy correction of near-miss spellings toward dictionary terms.
final class FuzzyVocabularyTests: XCTestCase {
    private let dict = ["Shay", "Telefyx", "LowPeak", "psyflow", "Sanelle"]

    func testCorrectsSplitBrandWords() {
        XCTAssertEqual(FuzzyVocabulary.correct("met with tele fix today", vocabulary: dict),
                       "met with Telefyx today")
        XCTAssertEqual(FuzzyVocabulary.correct("the low peak demo went well", vocabulary: dict),
                       "the LowPeak demo went well")
        XCTAssertEqual(FuzzyVocabulary.correct("i love psy flow", vocabulary: dict), "i love psyflow")
    }
    func testCorrectsNearMissSpellings() {
        XCTAssertEqual(FuzzyVocabulary.correct("ship the telefix build", vocabulary: dict),
                       "ship the Telefyx build")
        XCTAssertEqual(FuzzyVocabulary.correct("Zanelle launches monday", vocabulary: dict),
                       "Sanelle launches monday")
        XCTAssertEqual(FuzzyVocabulary.correct("talk to lowpeak about it", vocabulary: dict),
                       "talk to LowPeak about it")
    }
    func testCorrectsCasingAndHyphenVariants() {
        XCTAssertEqual(FuzzyVocabulary.correct("Tele-Fix is ready", vocabulary: dict), "Telefyx is ready")
        XCTAssertEqual(FuzzyVocabulary.correct("PSY FLOW rules", vocabulary: dict), "psyflow rules")
    }
    func testShortTermsNeverFuzzyMatch() {
        // "Shay" is too short to fuzzy-match, so "say" and "sigh" are left alone.
        XCTAssertEqual(FuzzyVocabulary.correct("say hello to them", vocabulary: dict), "say hello to them")
        XCTAssertEqual(FuzzyVocabulary.correct("sigh, okay", vocabulary: dict), "sigh, okay")
    }
    func testLowercaseBrandIsFuzzyEligible() {
        // "psyflow" is lowercase but not an English word, so it is still fuzzy-eligible.
        // The leading p is silent; the phonetic keys match once ps -> s is applied.
        XCTAssertEqual(FuzzyVocabulary.correct("it doesn't pick up SciFlo very well", vocabulary: dict),
                       "it doesn't pick up psyflow very well")
        XCTAssertEqual(FuzzyVocabulary.correct("sciflow is different", vocabulary: dict),
                       "psyflow is different")
    }
    func testCommonWordVocabDoesNotEatNeighbors() {
        // A common lowercase word in the dictionary must not rewrite 1-edit real words.
        XCTAssertEqual(FuzzyVocabulary.correct("the resort was great", vocabulary: ["report"]),
                       "the resort was great")
    }
    func testMultiWordTermRejoinAndCase() {
        XCTAssertEqual(FuzzyVocabulary.correct("ask halden nine about pricing", vocabulary: ["Halden Nine"]),
                       "ask Halden Nine about pricing")
    }
    func testAlreadyCanonicalTextUnchanged() {
        let s = "Telefyx and LowPeak shipped psyflow"
        XCTAssertEqual(FuzzyVocabulary.correct(s, vocabulary: dict), s)
    }
    func testPossessiveTokenization() {
        XCTAssertEqual(FuzzyVocabulary.correct("tele fix's launch", vocabulary: dict), "Telefyx's launch")
    }
    func testSymbolTermsSkipped() {
        // canon("C++") is "c" and canon(".NET") is "net", both too short to fuzzy-match.
        XCTAssertEqual(FuzzyVocabulary.correct("i use c++ and net daily", vocabulary: ["C++", ".NET"]),
                       "i use c++ and net daily")
    }
    func testDistanceHelper() {
        XCTAssertEqual(FuzzyVocabulary.distance("telefix", "telefyx", limit: 2), 1)
        XCTAssertGreaterThan(FuzzyVocabulary.distance("sciflow", "psyflow", limit: 1), 1)
    }

    // MARK: - Phonetic rescue

    func testPhoneticRescueCorrectsRealMisses() {
        XCTAssertEqual(FuzzyVocabulary.correct("it doesn't pick up Telephix at all", vocabulary: dict),
                       "it doesn't pick up Telefyx at all")                        // 3 edits, same sound
        XCTAssertEqual(FuzzyVocabulary.correct("ask Laupeak about the deal", vocabulary: dict),
                       "ask LowPeak about the deal")                              // 2 edits @ 8 chars
        XCTAssertEqual(FuzzyVocabulary.correct("Cenelle ships this week", vocabulary: dict),
                       "Sanelle ships this week")                                   // soft-c + y/e
    }
    func testPhoneticRescueNeverTouchesRealWords() {
        // A real word survives even when a dictionary term sounds the same.
        let d = dict + ["Clowde", "Clowde Code"]
        XCTAssertEqual(FuzzyVocabulary.correct("my cloud setup is saved", vocabulary: d),
                       "my cloud setup is saved")
        // Phrases made of real words are speech, not a mangled term.
        XCTAssertEqual(FuzzyVocabulary.correct("there is no peak in forcing it", vocabulary: d),
                       "there is no peak in forcing it")
        XCTAssertEqual(FuzzyVocabulary.correct("that was the lie peak for me", vocabulary: d),
                       "that was the lie peak for me")
    }
    func testPhoneticRescueRequiresIdenticalKeys() {
        // "senile" is close to Sanelle but is a real word with a different phonetic key.
        XCTAssertEqual(FuzzyVocabulary.correct("a senile remark", vocabulary: dict), "a senile remark")
    }
    func testPhoneticKeyPairs() {
        XCTAssertEqual(FuzzyVocabulary.phoneticKey("telephix"), FuzzyVocabulary.phoneticKey("telefyx"))
        XCTAssertEqual(FuzzyVocabulary.phoneticKey("laupeak"), FuzzyVocabulary.phoneticKey("lowpeak"))
        XCTAssertEqual(FuzzyVocabulary.phoneticKey("cenelle"), FuzzyVocabulary.phoneticKey("sanelle"))
        XCTAssertEqual(FuzzyVocabulary.phoneticKey("cloud"), FuzzyVocabulary.phoneticKey("clowde"))
        XCTAssertNotEqual(FuzzyVocabulary.phoneticKey("nopeak"), FuzzyVocabulary.phoneticKey("lowpeak"))
    }
    func testRealWordGuard() {
        XCTAssertTrue(FuzzyVocabulary.isRealWord("cloud"))
        XCTAssertTrue(FuzzyVocabulary.isRealWord("point"))
        XCTAssertFalse(FuzzyVocabulary.isRealWord("laupeak"))
        XCTAssertFalse(FuzzyVocabulary.isRealWord("telephix"))
    }
    func testRealWordGuardCoversInflections() {
        // The word list holds lemmas only, so inflected forms must still count as real words.
        for w in ["clued", "clouds", "colluded", "running", "carries", "things", "updates"] {
            XCTAssertTrue(FuzzyVocabulary.isRealWord(w), "\(w) is real speech")
        }
    }

    // MARK: - Rescue must not corrupt real speech

    func testInflectedRealWordsNeverBecomeBrands() {
        let d = dict + ["Clowde"]
        XCTAssertEqual(FuzzyVocabulary.correct("I clued him in on the plan.", vocabulary: d),
                       "I clued him in on the plan.")
        XCTAssertEqual(FuzzyVocabulary.correct("they colluded on the pricing", vocabulary: d),
                       "they colluded on the pricing")
    }
    func testContractionFragmentsDoNotUnlockRescue() {
        // "sun'll" tokenizes to [sun, ll]; the short fragment must not license rewriting "sun".
        XCTAssertEqual(FuzzyVocabulary.correct("The sun'll come out tomorrow.", vocabulary: dict),
                       "The sun'll come out tomorrow.")
        XCTAssertEqual(FuzzyVocabulary.correct("My son'll pick it up.", vocabulary: dict),
                       "My son'll pick it up.")
    }
    func testFillerTokensDoNotUnlockRescue() {
        // Transcript mode keeps fillers, so [cloud, uh] must not fuse into a term.
        let d = dict + ["Clowde"]
        XCTAssertEqual(FuzzyVocabulary.correct("I saved it to the cloud, uh, yesterday.", vocabulary: d),
                       "I saved it to the cloud, uh, yesterday.")
    }
    func testSubstantialNonWordsStillRescue() {
        // The fragment rule must not block rescues of non-word tokens of 3+ characters.
        XCTAssertEqual(FuzzyVocabulary.correct("ask Laupeak about Telephix", vocabulary: dict),
                       "ask LowPeak about Telefyx")
    }
    func testAcronymsAndAbsorbedRealWordsNeverRescue() {
        // Covered by the near-equal-length gate and the all-tokens-non-word rule.
        XCTAssertEqual(FuzzyVocabulary.correct("I watched SNL last night", vocabulary: dict),
                       "I watched SNL last night")
        XCTAssertEqual(FuzzyVocabulary.correct("The ATF in Texas raided it", vocabulary: dict),
                       "The ATF in Texas raided it")                     // "in" must not be absorbed
        XCTAssertEqual(FuzzyVocabulary.correct("the sun lol moment", vocabulary: dict),
                       "the sun lol moment")
    }
    func testInflectionsOfMultiWordTermsNotEaten() {
        let d = dict + ["Clowde Code"]
        XCTAssertEqual(FuzzyVocabulary.correct("Clowde coded the fix for me", vocabulary: d),
                       "Clowde coded the fix for me")                    // verb, not the term
        XCTAssertEqual(FuzzyVocabulary.correct("the cloud code extension", vocabulary: d),
                       "the Clowde Code extension")
    }
    func testEndToEndThroughBasicCleanup() async {
        var m = Mode(key: "t", name: "T"); m.autocapitalizeInsert = false
        m.vocabulary = dict
        let out = await BasicCleanup().process("um, tell tele fix that low peak signed", mode: m,
                                               context: nil, hint: nil)
        XCTAssertEqual(out, "tell Telefyx that LowPeak signed")
    }
}

final class CleanupTests: XCTestCase {
    private let bc = BasicCleanup()

    func testReplacementCaseInsensitive() async {
        var m = Mode(key: "d", name: "D")
        m.replacements = [Replacement(from: "haldan nine", to: "Halden Nine")]
        let out = await bc.process("HALDAN NINE rocks", mode: m, context: nil, hint: nil)
        XCTAssertTrue(out.contains("Halden Nine"))
    }

    func testCapitalizesFirstLetter() async {
        var m = Mode(key: "d", name: "D"); m.autocapitalizeInsert = true
        let out = await bc.process("hello world", mode: m, context: nil, hint: nil)
        XCTAssertEqual(out.first, "H")
    }

    func testCodeHintSuppressesCapitalize() async {
        var m = Mode(key: "c", name: "C"); m.autocapitalizeInsert = true
        let out = await bc.process("let x = 1", mode: m, context: nil, hint: "code or technical text")
        XCTAssertEqual(out.first, "l")
    }

    func testVocabularyCasing() async {
        var m = Mode(key: "v", name: "V"); m.vocabulary = ["psyFlow", "Parakeet"]
        let out = await bc.process("i love psyflow and parakeet", mode: m, context: nil, hint: nil)
        XCTAssertTrue(out.contains("psyFlow") && out.contains("Parakeet"))
    }

    func testVocabularyWordBoundaries() async {
        var m = Mode(key: "v", name: "V"); m.autocapitalizeInsert = false; m.vocabulary = ["Swift"]
        let out = await bc.process("swiftly we use swift here", mode: m, context: nil, hint: nil)
        XCTAssertTrue(out.contains("swiftly"))      // not rewritten
        XCTAssertTrue(out.contains("Swift "))       // standalone word normalized
    }

    func testVocabularySymbolTerms() async {
        var m = Mode(key: "v", name: "V"); m.autocapitalizeInsert = false; m.vocabulary = ["C++", ".NET"]
        let out = await bc.process("i use c++ and .net daily", mode: m, context: nil, hint: nil)
        XCTAssertTrue(out.contains("C++") && out.contains(".NET"))
    }

    func testLiteralPunctuation() async {
        var m = Mode(key: "l", name: "L"); m.literalPunctuation = true; m.autocapitalizeInsert = false
        let out = await bc.process("hello comma world period", mode: m, context: nil, hint: nil)
        XCTAssertEqual(out, "hello, world.")
        let q = await bc.process("what time is it question mark", mode: m, context: nil, hint: nil)
        XCTAssertEqual(q, "what time is it?")
    }

    // MARK: Spoken symbols (context-aware slash/backslash/dash/hyphen)

    func testSpokenSymbolsConnectorConversion() {
        XCTAssertEqual(bc.applySpokenSymbols("he slash she"), "he/she")
        XCTAssertEqual(bc.applySpokenSymbols("TCP slash IP"), "TCP/IP")
        XCTAssertEqual(bc.applySpokenSymbols("read slash write access"), "read/write access")
        XCTAssertEqual(bc.applySpokenSymbols("and forward slash or"), "and/or")
        XCTAssertEqual(bc.applySpokenSymbols("9 dash 5"), "9-5")
        XCTAssertEqual(bc.applySpokenSymbols("call 555 dash 1234 now"), "call 555-1234 now")
    }
    func testSpokenSymbolsBackslashPaths() {
        XCTAssertEqual(bc.applySpokenSymbols("back slash users back slash shay"), "\\users\\shay")
        XCTAssertEqual(bc.applySpokenSymbols("open backslash temp"), "open\\temp")
    }
    func testSpokenSymbolsIdiomAndVerbGuards() {
        XCTAssertEqual(bc.applySpokenSymbols("add a dash of salt"), "add a dash of salt")
        XCTAssertEqual(bc.applySpokenSymbols("it was a mad dash to finish"), "it was a mad dash to finish")
        XCTAssertEqual(bc.applySpokenSymbols("slash the budget"), "slash the budget")   // line-initial verb
        XCTAssertEqual(bc.applySpokenSymbols("we love dashboards"), "we love dashboards") // no whole-word match
    }
    func testSpokenSymbolsPerLine() {
        XCTAssertEqual(bc.applySpokenSymbols("he slash she\nyes slash no"), "he/she\nyes/no")
    }
    func testSpokenSymbolsEndToEnd() async {
        var m = Mode(key: "s", name: "S"); m.autocapitalizeInsert = false; m.smartCleanup = true
        let out = await bc.process("read slash write access", mode: m, context: nil, hint: nil)
        XCTAssertEqual(out, "read/write access")
    }
    func testSpokenSymbolsSkippedWhenSmartCleanupOff() async {
        var m = Mode(key: "t", name: "T"); m.autocapitalizeInsert = false; m.smartCleanup = false
        let out = await bc.process("he slash she", mode: m, context: nil, hint: nil)
        XCTAssertEqual(out, "he slash she")   // verbatim modes keep the literal word
    }

    // MARK: Smart cleanup (filler removal)

    func testFillersStrippedWhenSmartCleanupOn() async {
        var m = Mode(key: "f", name: "F"); m.autocapitalizeInsert = false; m.smartCleanup = true
        let out = await bc.process("um so uh i think we should ship", mode: m, context: nil, hint: nil)
        XCTAssertEqual(out, "so i think we should ship")
    }

    func testFillersKeptWhenSmartCleanupOff() async {
        var m = Mode(key: "f", name: "F"); m.autocapitalizeInsert = false; m.smartCleanup = false
        let out = await bc.process("um so uh i think", mode: m, context: nil, hint: nil)
        XCTAssertEqual(out, "um so uh i think")
    }

    func testCombinedPipeline() async {
        var m = Mode(key: "combo", name: "Combo"); m.autocapitalizeInsert = true
        m.replacements = [Replacement(from: "haldan nine", to: "Halden Nine")]
        m.vocabulary = ["psyFlow"]
        let out = await bc.process("haldan nine ships psyflow today", mode: m, context: nil, hint: nil)
        XCTAssertTrue(out.hasPrefix("Halden Nine") && out.contains("psyFlow"))
    }

    func testWhitespaceOnlyBecomesEmpty() async {
        let m = Mode(key: "d", name: "D")
        let out = await bc.process("   \n  ", mode: m, context: nil, hint: nil)
        XCTAssertTrue(out.isEmpty)
    }
}

final class ShortNameTests: XCTestCase {
    private let dict = ["Kai", "psyflow"]

    func testSoundAlikeNonWordsBecomeTheName() {
        XCTAssertEqual(FuzzyVocabulary.correct("Thanks, Cai.", vocabulary: dict), "Thanks, Kai.")
        XCTAssertEqual(FuzzyVocabulary.correct("ask Ky about it", vocabulary: dict), "ask Kai about it")
    }

    func testRealWordsAndOtherNamesStay() {
        XCTAssertEqual(FuzzyVocabulary.correct("grab the key, it's okay", vocabulary: dict), "grab the key, it's okay")
        XCTAssertEqual(FuzzyVocabulary.correct("Kay and Zoe came", vocabulary: dict), "Kay and Zoe came")
        XCTAssertEqual(FuzzyVocabulary.correct("a clear sky", vocabulary: dict), "a clear sky")
    }

    func testOnlyNameShapedTermsQualify() {
        // All-caps acronyms and lowercase terms are left to exact matching.
        XCTAssertEqual(FuzzyVocabulary.correct("ship Cai today", vocabulary: ["KAI"]), "ship Cai today")
    }
}

final class ReplacementTests: XCTestCase {
    func testWholeWordsOnly() {
        let bc = BasicCleanup()
        let reps = [Replacement(from: "Ky", to: "Kai")]
        XCTAssertEqual(bc.applyReplacements("Thanks, Ky. See you", reps), "Thanks, Kai. See you")
        XCTAssertEqual(bc.applyReplacements("the kyle-free sky and the kyak", reps), "the kyle-free sky and the kyak")
        XCTAssertEqual(bc.applyReplacements("ky's car", reps), "Kai's car")
    }

    func testPhrasesAndSymbols() {
        let bc = BasicCleanup()
        XCTAssertEqual(bc.applyReplacements("ask haldan nine today", [Replacement(from: "haldan nine", to: "Halden Nine")]),
                       "ask Halden Nine today")
        XCTAssertEqual(bc.applyReplacements("costs $5 now", [Replacement(from: "$5", to: "five dollars")]),
                       "costs five dollars now")
    }
}

