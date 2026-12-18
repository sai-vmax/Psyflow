import XCTest
@testable import psyFlow

final class EmailFormatterTests: XCTestCase {

    func testGreetingGetsCommaAndBlankLineAndClosingAppended() {
        // The greeting gets a comma and blank line; a missing closing is appended.
        XCTAssertEqual(EmailFormatter.tidy("Hi John\nthanks for the update."),
                       "Hi John,\n\nThanks for the update.\n\nThanks,")
    }

    func testMergedGreetingIsSplitOntoItsOwnLine() {
        XCTAssertEqual(EmailFormatter.tidy("Hey John, just wanted to follow up on the proposal.\n\nThanks,"),
                       "Hey John,\n\nJust wanted to follow up on the proposal.\n\nThanks,")
    }

    func testSingleBreakBetweenParagraphsPromoted() {
        XCTAssertEqual(EmailFormatter.tidy("Hi,\n\nFirst topic here.\nSecond topic here.\n\nThanks,"),
                       "Hi,\n\nFirst topic here.\n\nSecond topic here.\n\nThanks,")
    }

    func testClosingGetsBlankLineBeforeAndComma() {
        XCTAssertEqual(EmailFormatter.tidy("Hi,\n\nSee attached.\nThanks"),
                       "Hi,\n\nSee attached.\n\nThanks,")
    }

    func testSignatureStaysAdjacentToClosing() {
        let s = "Hi,\n\nSee attached.\n\nThanks,\nSia"
        XCTAssertEqual(EmailFormatter.tidy(s), s, "closing→signature must not gain a blank line")
    }

    func testListsAreNotExplodedButAreCapitalized() {
        // List lines keep single spacing and get sentence caps.
        XCTAssertEqual(EmailFormatter.tidy("Hi team,\n\nTwo things:\n- demo moved to Thursday\n- review the pricing doc\n\nThanks,"),
                       "Hi team,\n\nTwo things:\n- Demo moved to Thursday\n- Review the pricing doc\n\nThanks,")
    }

    func testCollapsesExcessBlankLinesAndCRLF() {
        XCTAssertEqual(EmailFormatter.tidy("Hi,\r\n\r\n\r\n\r\nBody here.\n\n\nThanks,"),
                       "Hi,\n\nBody here.\n\nThanks,")
    }

    func testSentenceCapitalizationAndFirstPersonI() {
        XCTAssertEqual(EmailFormatter.tidy("Hi,\n\nthe report is done. i'll send it friday. i think it's solid.\n\nthanks,"),
                       "Hi,\n\nThe report is done. I'll send it friday. I think it's solid.\n\nThanks,")
    }

    func testCamelCaseBrandNotCapitalized() {
        XCTAssertEqual(EmailFormatter.capitalizeSentences("psyFlow shipped. iPhone next."),
                       "psyFlow shipped. iPhone next.")
    }

    func testDecimalsDoNotTriggerCapitalization() {
        XCTAssertEqual(EmailFormatter.capitalizeSentences("it costs 3.50 per seat"),
                       "It costs 3.50 per seat")
    }

    func testIdempotentOnWellFormedEmail() {
        let good = "Hey Mike,\n\nNumbers look strong. Revenue is up 12 percent.\n\nWe should talk before the board meeting.\n\nThanks,"
        XCTAssertEqual(EmailFormatter.tidy(good), good)
        XCTAssertEqual(EmailFormatter.tidy(EmailFormatter.tidy(good)), EmailFormatter.tidy(good))
    }

    func testPlainSingleLineGetsCapsAndPeriodOnly() {
        // Fallback when the LLM fails: no invented greeting or closing, just caps and a final period.
        XCTAssertEqual(EmailFormatter.tidy("hey can you send me the q3 report by friday thanks"),
                       "Hey can you send me the q3 report by friday thanks.")
    }

    func testClosingVariantsRecognized() {
        for c in ["Thanks", "thanks,", "Best regards", "Cheers!", "Kind regards,", "Talk soon"] {
            XCTAssertTrue(EmailFormatter.isClosing(c), c)
        }
        for notC in ["Thanks for everything today", "Best of luck with it", "The regards were passed along"] {
            XCTAssertFalse(EmailFormatter.isClosing(notC), notC)
        }
    }

    func testGreetingVariantsRecognized() {
        for g in ["Hi John,", "hey team", "Hello,", "Good morning Sarah,", "Dear John Smith,"] {
            XCTAssertTrue(EmailFormatter.isGreeting(g), g)
        }
        for notG in ["Hi hope this finds you well. So about the demo",
                     "hey can you send me the q3 report by friday thanks",
                     "hi sarah quick update on the deployment"] {
            XCTAssertFalse(EmailFormatter.isGreeting(notG), "sentence starting with a greeting word is not a greeting line: \(notG)")
        }
    }
}
