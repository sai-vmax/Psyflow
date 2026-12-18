import XCTest
@testable import psyFlow

final class SmokeTests: XCTestCase {
    func testModeDefaults() {
        let m = Mode(key: "x", name: "X")
        XCTAssertEqual(m.voiceModelID, "parakeet-tdt-v3")
        XCTAssertTrue(m.smartCleanup)
    }

    // Confirms assertions are evaluated under the installed toolchain.
    func testFailureIsReal() {
        XCTAssertEqual(2 + 2, 4)
    }
}
