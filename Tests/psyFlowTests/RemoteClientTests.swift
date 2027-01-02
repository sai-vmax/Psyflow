import Carbon.HIToolbox
import XCTest
@testable import psyFlow

final class RemoteClientTests: XCTestCase {
    func testMoonlightIsARemoteClient() {
        XCTAssertTrue(TextInserter.isRemoteClient("com.moonlight-stream.Moonlight"))
        XCTAssertTrue(TextInserter.isRemoteClient("tv.parsec.www"))
        XCTAssertFalse(TextInserter.isRemoteClient("com.apple.TextEdit"))
        XCTAssertFalse(TextInserter.isRemoteClient(nil))
    }

    func testMoonlightPasteShortcut() {
        let events = TextInserter.moonlightPasteEvents(nil)
        let keys = events.map { Int($0.getIntegerValueField(.keyboardEventKeycode)) }
        XCTAssertEqual(keys, [kVK_Control, kVK_Option, kVK_Shift, kVK_ANSI_V,
                              kVK_ANSI_V, kVK_Shift, kVK_Option, kVK_Control])
        XCTAssertEqual(events.map(\.type), [.flagsChanged, .flagsChanged, .flagsChanged, .keyDown,
                                            .keyUp, .flagsChanged, .flagsChanged, .flagsChanged])

        let held: CGEventFlags = [.maskControl, .maskAlternate, .maskShift]
        XCTAssertTrue(events[3].flags.isSuperset(of: held))
        XCTAssertFalse(events[3].flags.contains(.maskCommand))
        XCTAssertTrue(events[7].flags.isDisjoint(with: held))
        XCTAssertTrue(events.allSatisfy {
            $0.getIntegerValueField(.eventSourceUserData) == TextInserter.syntheticEventTag
        })
    }
}
