import XCTest
@testable import psyFlow

final class ModeActivationTests: XCTestCase {

    private func email() -> Mode {
        var m = Mode(key: "email", name: "Email")
        m.activationApps = ["com.apple.mail", "com.superhuman.electron"]
        m.activationSites = ["mail.google.com"]
        return m
    }

    func testMatchesByApp() {
        XCTAssertNotNil(email().activationScore(appBundleID: "com.apple.mail", url: nil))
    }

    func testMatchesByURL() {
        XCTAssertNotNil(email().activationScore(appBundleID: nil, url: "https://mail.google.com/u/0"))
    }

    func testRejectsNonMatch() {
        XCTAssertNil(email().activationScore(appBundleID: "com.apple.Safari", url: "https://x.com"))
    }

    /// App and site matches are OR'd, so Gmail in Chrome matches via the site alone.
    func testGmailInChromeActivatesViaSite() {
        XCTAssertNotNil(email().activationScore(appBundleID: "com.google.Chrome",
                                                url: "https://mail.google.com/mail/u/6/#inbox"))
    }

    func testSiteScoresHigherThanApp() {
        let site = email().activationScore(appBundleID: "x", url: "https://mail.google.com/") ?? 0
        let app = email().activationScore(appBundleID: "com.apple.mail", url: nil) ?? 0
        XCTAssertGreaterThan(site, app)
    }

    func testTriggerlessProfileNeverAutoActivates() {
        let d = Mode(key: "default", name: "Default")
        XCTAssertNil(d.activationScore(appBundleID: "com.apple.mail", url: "https://mail.google.com/"))
    }

    /// The Document profile covers the Word app and Google Docs in a browser.
    func testDocumentProfileWordAndGoogleDocs() {
        var doc = Mode(key: "document", name: "Document")
        doc.activationApps = ["com.microsoft.Word", "com.apple.iWork.Pages"]
        doc.activationSites = ["docs.google.com", "officeapps.live.com"]
        XCTAssertNotNil(doc.activationScore(appBundleID: "com.microsoft.Word", url: nil), "Word app")
        XCTAssertNotNil(doc.activationScore(appBundleID: "com.google.Chrome",
                                            url: "https://docs.google.com/document/d/abc"), "Docs in Chrome")
        XCTAssertNil(doc.activationScore(appBundleID: "com.google.Chrome", url: "https://news.example.com"))
    }
}
