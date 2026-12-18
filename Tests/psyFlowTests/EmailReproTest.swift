import XCTest
@testable import psyFlow

/// A Gmail compose dictation that skipped email formatting, and the hint-precedence rule behind it.
final class EmailReproTests: XCTestCase {
    private let dictated = "Hi Morgan,\n\nhow are you doing? Just making sure you got my last message. I got your link for the case study. Look forward to hearing from you soon. Let me know if next week works for a meeting.\n\nBest regards,"

    func testRealRunBodyGetsCapitalized() {
        XCTAssertTrue(EmailFormatter.tidy(dictated).contains("How are you doing?"))
    }

    func testRealRunBodyGetsParagraphBreaks() {
        let tidied = EmailFormatter.tidy(dictated)
        let paragraphs = tidied.components(separatedBy: "\n\n")
        XCTAssertGreaterThanOrEqual(paragraphs.count, 4,
            "greeting + ≥2 body paragraphs + closing; got \(paragraphs.count): \(tidied)")
    }

    // Gmail labels its compose box "Message Body", so the field hint reads as a chat message.
    // That generic hint must not shadow the catalog's "email" hint.
    func testGmailComposeBodyResolvesToEmailHint() {
        XCTAssertEqual(ContextDetector.resolveHint(fieldHint: "a chat message", catalogHint: "email"), "email")
    }
    func testSpecificFieldHintsStillWin() {
        XCTAssertEqual(ContextDetector.resolveHint(fieldHint: "email subject line", catalogHint: "email"),
                       "email subject line", "subject box must NOT get body layout")
        XCTAssertEqual(ContextDetector.resolveHint(fieldHint: "short search query", catalogHint: "email"),
                       "short search query", "Gmail search box is a query, not an email")
        XCTAssertEqual(ContextDetector.resolveHint(fieldHint: "a chat message", catalogHint: "casual text message"),
                       "a chat message", "real chat contexts keep the chat hint")
        XCTAssertEqual(ContextDetector.resolveHint(fieldHint: nil, catalogHint: "email"), "email")
    }
}

final class ParagraphizeTests: XCTestCase {
    func testShortBodyUntouched() {
        XCTAssertEqual(EmailFormatter.paragraphize("One. Two. Three."), ["One. Two. Three."])
    }
    func testFiveSentencesSplitBalanced() {
        let five = "A one. B two. C three. D four. E five."
        let chunks = EmailFormatter.paragraphize(five)
        XCTAssertEqual(chunks, ["A one. B two. C three.", "", "D four. E five."])
    }
    func testFourSentencesAvoidOrphan() {
        let four = "A one. B two. C three. D four."
        XCTAssertEqual(EmailFormatter.paragraphize(four), ["A one. B two.", "", "C three. D four."])
    }
    func testSentenceSplitterRespectsLowercaseContinuation() {
        XCTAssertEqual(EmailFormatter.splitSentences("meet at 5 p.m. we should prep before"),
                       ["meet at 5 p.m. we should prep before"], "lowercase after abbreviation ≠ boundary")
    }
    func testSentenceSplitterBasics() {
        XCTAssertEqual(EmailFormatter.splitSentences("It works! Really? Yes."),
                       ["It works!", "Really?", "Yes."])
    }
}
