import XCTest
@testable import psyFlow

final class SpokenNumbersTests: XCTestCase {
    func testMagnitudesWithGrouping() {
        XCTAssertEqual(SpokenNumbers.convert("it costs twelve thousand five hundred dollars"),
                       "it costs $12,500")
        XCTAssertEqual(SpokenNumbers.convert("about three million users"), "about 3 million users")
        XCTAssertEqual(SpokenNumbers.convert("one hundred and five orders"), "105 orders")
    }
    func testDecimals() {
        XCTAssertEqual(SpokenNumbers.convert("rated four point five stars"), "rated 4.5 stars")
        XCTAssertEqual(SpokenNumbers.convert("pi is three point one four"), "pi is 3.14")
    }
    func testVersionNumbers() {
        // What the speech model actually wrote: the first part as figures, the rest as words.
        XCTAssertEqual(SpokenNumbers.convert("Before we do the 1.0 point eight update"), "Before we do the 1.0.8 update")
        XCTAssertEqual(SpokenNumbers.convert("push out an update v 1.0 point two for this?"), "push out an update v1.0.2 for this?")
        XCTAssertEqual(SpokenNumbers.convert("do a 1.0 point three with all the fixes"), "do a 1.0.3 with all the fixes")
        XCTAssertEqual(SpokenNumbers.convert("ship 1.0 point 8 today"), "ship 1.0.8 today")
        XCTAssertEqual(SpokenNumbers.convert("ship 1 point 0 point 8."), "ship 1.0.8.")
        // All words.
        XCTAssertEqual(SpokenNumbers.convert("one point oh point eight"), "1.0.8")
        XCTAssertEqual(SpokenNumbers.convert("release one point zero point eight."), "release 1.0.8.")
        XCTAssertEqual(SpokenNumbers.convert("version two point three point one"), "version 2.3.1")
        XCTAssertEqual(SpokenNumbers.convert("version ten point one point twelve"), "version 10.1.12")
        XCTAssertEqual(SpokenNumbers.convert("on macOS ten point fifteen point seven"), "on macOS 10.15.7")
        XCTAssertEqual(SpokenNumbers.convert("pi is three point fourteen"), "pi is three point 14", "ambiguous, left as before")
        XCTAssertEqual(SpokenNumbers.convert("version three point two"), "version 3.2")
        XCTAssertEqual(SpokenNumbers.convert("upgrade to version three"), "upgrade to version 3")
        XCTAssertEqual(SpokenNumbers.convert("We recently just released two point oh of it"), "We recently just released 2.0 of it")
        XCTAssertEqual(SpokenNumbers.convert("we're on two point oh, finally"), "we're on 2.0, finally")
        XCTAssertEqual(SpokenNumbers.convert("go to v two point one"), "go to v2.1")
        XCTAssertEqual(SpokenNumbers.convert("running Parakeet V three and"), "running Parakeet V3 and")
        XCTAssertEqual(SpokenNumbers.convert("is it still V two or V 2.5?"), "is it still V2 or V2.5?")
        XCTAssertEqual(SpokenNumbers.convert("a V 8 engine"), "a V8 engine")
        XCTAssertEqual(SpokenNumbers.convert("TV 4,000 units"), "TV 4,000 units")
    }
    func testVersionRulesLeaveOtherNumbersAlone() {
        XCTAssertEqual(SpokenNumbers.convert("three point five million dollars"), "$3.5 million")
        XCTAssertEqual(SpokenNumbers.convert("4 point 5 percent"), "4.5%")
        XCTAssertEqual(SpokenNumbers.convert("zero point oh five"), "0.05")
        XCTAssertEqual(SpokenNumbers.convert("he's a two point guard"), "he's a two point guard")
        XCTAssertEqual(SpokenNumbers.convert("we made 2 points"), "we made 2 points")
        XCTAssertEqual(SpokenNumbers.convert("that's my 1 point"), "that's my 1 point")
        XCTAssertEqual(SpokenNumbers.convert("it was two point oh my god"), "it was two point oh my god")
        XCTAssertEqual(SpokenNumbers.convert("we sold two. Point eight was next"), "we sold two. Point eight was next")
        XCTAssertEqual(SpokenNumbers.convert("see you at 8.30"), "see you at 8:30")
        XCTAssertEqual(SpokenNumbers.convert("the version you sent"), "the version you sent")
        XCTAssertEqual(SpokenNumbers.convert("one version of it"), "one version of it")
    }
    func testPercent() {
        XCTAssertEqual(SpokenNumbers.convert("revenue grew forty five percent this year"),
                       "revenue grew 45% this year")
    }
    func testCompoundTens() {
        XCTAssertEqual(SpokenNumbers.convert("twenty three people came"), "23 people came")
        XCTAssertEqual(SpokenNumbers.convert("she is seventeen"), "she is 17")
    }
    func testSmallLoneWordsStayWords() {
        XCTAssertEqual(SpokenNumbers.convert("one of us must go"), "one of us must go")
        XCTAssertEqual(SpokenNumbers.convert("give me five"), "give me five")
        XCTAssertEqual(SpokenNumbers.convert("no one knows"), "no one knows")
    }
    func testPunctuationPreserved() {
        XCTAssertEqual(SpokenNumbers.convert("we sold fifty, maybe sixty."), "we sold 50, maybe 60.")
    }
    func testOrdinalsUntouched() {
        XCTAssertEqual(SpokenNumbers.convert("the first and second items"), "the first and second items")
    }

    // MARK: - Times

    func testTimesWithMarkers() {
        XCTAssertEqual(SpokenNumbers.convert("I'll pick you up at eight PM"),
                       "I'll pick you up at 8 PM")
        XCTAssertEqual(SpokenNumbers.convert("see you at eight thirty PM."), "see you at 8:30 PM.")
        XCTAssertEqual(SpokenNumbers.convert("the standup is at eleven fifteen AM"),
                       "the standup is at 11:15 AM")
        XCTAssertEqual(SpokenNumbers.convert("dinner at seven o'clock"), "dinner at 7 o'clock")
    }
    func testAnchoredTimesWithoutMarker() {
        XCTAssertEqual(SpokenNumbers.convert("I'll be there at eight thirty"), "I'll be there at 8:30")
        XCTAssertEqual(SpokenNumbers.convert("pick me up at nine forty five"), "pick me up at 9:45")
    }
    func testUnanchoredTimePairsStayWordsEntirely() {
        // The additive reading ("38") is always wrong; without an anchor we keep the words.
        XCTAssertEqual(SpokenNumbers.convert("room eight thirty is booked"), "room eight thirty is booked")
        XCTAssertEqual(SpokenNumbers.convert("eight thirty could work"), "eight thirty could work")
    }
    func testLoneSmallNumberWithoutMarkerStillStaysAWord() {
        XCTAssertEqual(SpokenNumbers.convert("I saw eight birds"), "I saw eight birds")
    }

    // MARK: - Years

    func testYears() {
        XCTAssertEqual(SpokenNumbers.convert("we launched in twenty twenty five"),
                       "we launched in 2025")
        XCTAssertEqual(SpokenNumbers.convert("back in nineteen ninety nine"), "back in 1999")
        XCTAssertEqual(SpokenNumbers.convert("twenty five people came"), "25 people came")   // not a year
    }
    func testUnanchoredYearShapesStayWords() {
        // Without an "in/since/by" anchor these are amounts or ranges. A money word makes
        // the amount reading unambiguous; otherwise the words stay.
        XCTAssertEqual(SpokenNumbers.convert("the ticket costs nineteen fifty dollars"),
                       "the ticket costs $19.50")
        XCTAssertEqual(SpokenNumbers.convert("give me twenty thirty seconds"),
                       "give me twenty thirty seconds")
    }

    // MARK: - Connectives and digit strings

    func testAndConnectsOnlyAfterScaleWords() {
        XCTAssertEqual(SpokenNumbers.convert("invite between twenty and thirty people"),
                       "invite between 20 and 30 people")   // not added together
        XCTAssertEqual(SpokenNumbers.convert("one hundred and five orders"), "105 orders")
        XCTAssertEqual(SpokenNumbers.convert("three thousand and ninety words"), "3,090 words")
    }
    func testSpokenDigitStringsConcatenate() {
        XCTAssertEqual(SpokenNumbers.convert("my extension is eight eight two two"),
                       "my extension is 8822")               // concatenated, not summed
        XCTAssertEqual(SpokenNumbers.convert("call nine one one now"), "call 911 now")
    }
    func testDecimalsNeverCrossPunctuationOnPointItself() {
        XCTAssertEqual(SpokenNumbers.convert("the score was eight point. Five players left"),
                       "the score was eight point. Five players left")
        XCTAssertEqual(SpokenNumbers.convert("the ratio is three point one four. Percent signs everywhere"),
                       "the ratio is 3.14. Percent signs everywhere")
    }

    // MARK: - Phrase boundaries

    func testHundredsAndScalesStillCompose() {
        XCTAssertEqual(SpokenNumbers.convert("one hundred twenty five orders"), "125 orders")
        XCTAssertEqual(SpokenNumbers.convert("three thousand ninety words"), "3,090 words")
    }
    func testNumberPhrasesNeverCrossPunctuation() {
        // A sentence break must not fuse "eight. Point five percent" into "8.5%".
        XCTAssertEqual(SpokenNumbers.convert("count to eight. Point five percent is fine"),
                       "count to eight. Point five percent is fine")
    }
    func testCurrencyNotation() {
        XCTAssertEqual(SpokenNumbers.convert("it costs forty five dollars"), "it costs $45")
        XCTAssertEqual(SpokenNumbers.convert("twelve thousand five hundred dollars"), "$12,500")
        XCTAssertEqual(SpokenNumbers.convert("the total is forty five dollars and fifty cents"),
                       "the total is $45.50")
        XCTAssertEqual(SpokenNumbers.convert("the total is forty five dollars fifty cents"),
                       "the total is $45.50")
        XCTAssertEqual(SpokenNumbers.convert("the total is forty five dollars and five cents"),
                       "the total is $45.05")
        XCTAssertEqual(SpokenNumbers.convert("the price is 45.50 dollars"), "the price is $45.50")
        XCTAssertEqual(SpokenNumbers.convert("the price is 45.5 dollars"), "the price is $45.50")
        XCTAssertEqual(SpokenNumbers.convert("the price is 45.0 dollars"), "the price is $45")
        XCTAssertEqual(SpokenNumbers.convert("the price is 45 dollars"), "the price is $45")
        XCTAssertEqual(SpokenNumbers.convert("five dollars even"), "$5 even")               // money word makes it unambiguous
        XCTAssertEqual(SpokenNumbers.convert("nineteen fifty dollars"), "$19.50")
        XCTAssertEqual(SpokenNumbers.convert("50 cents"), "50 cents")                   // standalone cents stays digit+word
    }
    func testThroughBasicCleanupGatedOnSmartCleanup() async {
        var m = Mode(key: "t", name: "T"); m.autocapitalizeInsert = false
        m.smartCleanup = true
        let on = await BasicCleanup().process("we need twenty five units", mode: m, context: nil, hint: nil)
        XCTAssertEqual(on, "we need 25 units")
        m.smartCleanup = false
        let off = await BasicCleanup().process("we need twenty five units", mode: m, context: nil, hint: nil)
        XCTAssertEqual(off, "we need twenty five units", "Transcript-style modes stay raw")
    }

    // MARK: - Large amounts, currency and clock times

    func testLargeRoundAmountsKeepScaleWord() {
        XCTAssertEqual(SpokenNumbers.convert("the budget is fifteen million dollars"), "the budget is $15 million")
        XCTAssertEqual(SpokenNumbers.convert("if I were to say thirty five trillion."), "if I were to say 35 trillion.")
        XCTAssertEqual(SpokenNumbers.convert("two hundred fifty billion"), "250 billion")
        XCTAssertEqual(SpokenNumbers.convert("two million five hundred thousand"), "2,500,000")   // mixed stays grouped
        XCTAssertEqual(SpokenNumbers.convert("we have two thousand users"), "we have 2,000 users")
        XCTAssertEqual(SpokenNumbers.convert("three hundred thousand dollars"), "$300,000")
    }

    func testScaledAndUSDollarForms() {
        XCTAssertEqual(SpokenNumbers.convert("Like 35 trillion US dollars."), "Like $35 trillion.")
        XCTAssertEqual(SpokenNumbers.convert("The debt is US$35 trillion."), "The debt is $35 trillion.")
        XCTAssertEqual(SpokenNumbers.convert("the debt is us$35 trillion"), "the debt is $35 trillion")
        XCTAssertEqual(SpokenNumbers.convert("worth 1.2 million dollars"), "worth $1.2 million")
        XCTAssertEqual(SpokenNumbers.convert("raised 15 million dollars versus 2,000 dollars"),
                       "raised $15 million versus $2,000")
        XCTAssertEqual(SpokenNumbers.convert("it was 40 US dollars"), "it was $40")
        XCTAssertEqual(SpokenNumbers.convert("about USD 500 total"), "about $500 total")
        XCTAssertEqual(SpokenNumbers.convert("$15 million"), "$15 million")   // already canonical
    }

    func testBucks() {
        XCTAssertEqual(SpokenNumbers.convert("Give me 20 bucks."), "Give me $20.")
        XCTAssertEqual(SpokenNumbers.convert("give me twenty bucks"), "give me $20")
        XCTAssertEqual(SpokenNumbers.convert("It's about 50 cents."), "It's about 50 cents.")
    }

    func testNumericClockTimesFromSpeechModel() {
        XCTAssertEqual(SpokenNumbers.convert("I'll pick you up at 8 p.m."), "I'll pick you up at 8 PM.")
        XCTAssertEqual(SpokenNumbers.convert("The call is at 10.15 a.m. tomorrow."), "The call is at 10:15 AM tomorrow.")
        XCTAssertEqual(SpokenNumbers.convert("at 8 p.m. Then we eat."), "at 8 PM. Then we eat.")
        XCTAssertEqual(SpokenNumbers.convert("Let's meet at 8.30."), "Let's meet at 8:30.")
        XCTAssertEqual(SpokenNumbers.convert("open 9am to 5pm"), "open 9 AM to 5 PM")
        XCTAssertEqual(SpokenNumbers.convert("rates at 2.50 percent"), "rates at 2.50%")   // not a time
        XCTAssertEqual(SpokenNumbers.convert("version 2.5 is out"), "version 2.5 is out")
    }
}

/// Ordinals: 10th and up as figures everywhere; first–ninth stay words except in dates.
final class OrdinalTests: XCTestCase {
    func testTenAndUpBecomeFigures() {
        XCTAssertEqual(SpokenNumbers.convert("Meet me on the twenty-first."), "Meet me on the 21st.")
        XCTAssertEqual(SpokenNumbers.convert("meet me on the twenty first"), "meet me on the 21st")
        XCTAssertEqual(SpokenNumbers.convert("the fifteenth floor"), "the 15th floor")
        XCTAssertEqual(SpokenNumbers.convert("the twentieth century"), "the 20th century")
        XCTAssertEqual(SpokenNumbers.convert("our thirty third order"), "our 33rd order")
        XCTAssertEqual(SpokenNumbers.convert("the eleventh and twelfth"), "the 11th and 12th")
        XCTAssertEqual(SpokenNumbers.convert("the twenty second time"), "the 22nd time")
    }

    func testSmallOrdinalsStayWordsOutsideDates() {
        XCTAssertEqual(SpokenNumbers.convert("first of all, this is the third time"), "first of all, this is the third time")
        XCTAssertEqual(SpokenNumbers.convert("on second thought"), "on second thought")
        XCTAssertEqual(SpokenNumbers.convert("due June first"), "due June 1st")
        XCTAssertEqual(SpokenNumbers.convert("the third of March works"), "the 3rd of March works")
    }

    func testFractionsLeftAsSpoken() {
        XCTAssertEqual(SpokenNumbers.convert("a tenth of a second"), "a tenth of a second")
        XCTAssertEqual(SpokenNumbers.convert("one twentieth of it"), "one twentieth of it")
    }
}
