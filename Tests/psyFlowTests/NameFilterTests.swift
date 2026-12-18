import XCTest
@testable import psyFlow

/// Same cases as community/worker/test.mjs (NameFilterCases.swift is generated from
/// community/worker/name-cases.json). Failures report counts only, never list contents.
final class NameFilterTests: XCTestCase {
    func testBlockedInEveryDisguise() {
        let missed = NameFilterCases.blocked.filter { !NameFilter.isOffensive($0) }
        XCTAssertEqual(missed.count, 0, "\(missed.count) blocked case(s) passed the filter")
    }

    func testOrdinaryNamesPass() {
        let wrong = NameFilterCases.allowed.filter { (try? NameFilter.validate($0).get()) == nil }
        XCTAssertEqual(wrong, [], "allowed names rejected")
    }

    func testFormatRules() {
        for (name, code) in NameFilterCases.format {
            let got: String
            switch NameFilter.checkFormat(name) {
            case .success: got = "ok"
            case .failure(let p): got = p.rawValue
            }
            XCTAssertEqual(got, code, "format case \(name.debugDescription)")
        }
    }

    func testUniquenessIgnoresCaseAndDashesOnly() {
        for (a, b) in NameFilterCases.sameName { XCTAssertEqual(NameFilter.key(a), NameFilter.key(b)) }
        for (a, b) in NameFilterCases.differentName { XCTAssertNotEqual(NameFilter.key(a), NameFilter.key(b)) }
    }

    func testRejectionMessageIsGeneric() {
        XCTAssertEqual(NameFilter.validate("Big-Fuck-Guy"), .failure(.blocked))
        XCTAssertEqual(NameFilter.Problem.blocked.message, "That name isn't allowed. Please choose another.")
    }

    func testWordSplitting() {
        XCTAssertEqual(NameFilter.splitWords("xXBigOwl-1"), ["x", "X", "Big", "Owl", "1"])
        XCTAssertEqual(NameFilter.splitWords("HTTPServer"), ["HTTP", "Server"])
    }
}
