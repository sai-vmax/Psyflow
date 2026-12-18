import XCTest
@testable import psyFlow

final class MicrophoneSelectionTests: XCTestCase {
    private let builtIn = MicCandidate(uid: "builtin", name: "MacBook Pro Microphone", transport: .builtIn)
    private let usb = MicCandidate(uid: "usb", name: "USB Microphone", transport: .usb)
    private let airpods = MicCandidate(uid: "airpods", name: "AirPods Pro", transport: .bluetooth)
    private let blackhole = MicCandidate(uid: "BlackHole2ch_UID", name: "BlackHole 2ch", transport: .virtual)
    private let aggregate = MicCandidate(uid: "agg", name: "Aggregate Device", transport: .virtual, isVirtual: true)
    private let zoom = MicCandidate(uid: "zoom", name: "ZoomAudioDevice", transport: .other)

    private func pick(_ devices: [MicCandidate], _ priority: [String] = [], avoidBluetooth: Bool = true,
                      systemDefault: String? = nil) -> String? {
        MicSelection.choose(from: devices, priority: priority, avoidBluetooth: avoidBluetooth,
                            systemDefaultUID: systemDefault)?.uid
    }

    // MARK: Priority list

    func testFirstPriorityEntryWins() {
        let choice = MicSelection.choose(from: [builtIn, usb, airpods], priority: ["usb", "builtin"],
                                         avoidBluetooth: true, systemDefaultUID: "builtin")
        XCTAssertEqual(choice, MicSelection.Choice(uid: "usb", reason: .priority(0)))
    }

    func testFallsBackWhenTopEntryMissing() {
        // Lid closed: built-in mic gone, next entry is used.
        let choice = MicSelection.choose(from: [usb, airpods], priority: ["builtin", "usb"], avoidBluetooth: true)
        XCTAssertEqual(choice, MicSelection.Choice(uid: "usb", reason: .priority(1)))
    }

    func testDeadOrOutputOnlyEntriesAreSkipped() {
        var deadUSB = usb; deadUSB.isAlive = false
        var outputOnly = builtIn; outputOnly.isInput = false
        let choice = MicSelection.choose(from: [deadUSB, outputOnly, airpods],
                                         priority: ["usb", "builtin", "airpods"], avoidBluetooth: true)
        XCTAssertEqual(choice, MicSelection.Choice(uid: "airpods", reason: .priority(2)))
    }

    func testNoListedDeviceConnectedFallsBackToAutomatic() {
        XCTAssertEqual(pick([builtIn, airpods], ["usb"]), "builtin")
    }

    // MARK: Bluetooth

    func testBluetoothAvoidedByDefaultEvenWhenSystemDefault() {
        let choice = MicSelection.choose(from: [airpods, builtIn], priority: [],
                                         avoidBluetooth: true, systemDefaultUID: "airpods")
        XCTAssertEqual(choice, MicSelection.Choice(uid: "builtin", reason: .automatic))
    }

    func testBluetoothUsedWhenOnlyRealInput() {
        XCTAssertEqual(pick([airpods, blackhole], systemDefault: "BlackHole2ch_UID"), "airpods")
    }

    func testBluetoothUsedWhenPrioritized() {
        XCTAssertEqual(pick([builtIn, airpods], ["airpods"]), "airpods")
    }

    func testBluetoothSystemDefaultHonoredWhenAvoidanceOff() {
        XCTAssertEqual(pick([builtIn, airpods], avoidBluetooth: false, systemDefault: "airpods"), "airpods")
    }

    func testNonBluetoothSystemDefaultIsKept() {
        let choice = MicSelection.choose(from: [builtIn, usb], priority: [],
                                         avoidBluetooth: true, systemDefaultUID: "usb")
        XCTAssertEqual(choice, MicSelection.Choice(uid: "usb", reason: .systemDefault))
    }

    func testAutomaticPrefersBuiltInThenUSB() {
        XCTAssertEqual(pick([airpods, usb, builtIn]), "builtin")
        XCTAssertEqual(pick([airpods, usb]), "usb")
    }

    // MARK: Virtual devices

    func testVirtualDevicesSkippedAutomatically() {
        XCTAssertEqual(pick([blackhole, aggregate, zoom, usb], systemDefault: "BlackHole2ch_UID"), "usb")
    }

    func testLoopbackNamesDetectedWithoutVirtualTransport() {
        let teams = MicCandidate(uid: "teams", name: "Microsoft Teams Audio", transport: .other)
        XCTAssertTrue(MicSelection.isVirtual(teams))
        XCTAssertTrue(MicSelection.isVirtual(zoom))
        XCTAssertFalse(MicSelection.isVirtual(usb))
        XCTAssertEqual(pick([teams, airpods]), "airpods")
    }

    func testVirtualUsedWhenPrioritized() {
        XCTAssertEqual(pick([builtIn, blackhole], ["BlackHole2ch_UID"]), "BlackHole2ch_UID")
    }

    func testOnlyVirtualInputsReturnsNil() {
        XCTAssertNil(pick([blackhole, aggregate]))
        XCTAssertNil(pick([]))
    }

    // MARK: Migration and persistence

    func testLegacyUIDBecomesTopOfList() {
        XCTAssertEqual(MicSelection.migratedPriority(stored: nil, legacyUID: "usb"), ["usb"])
        XCTAssertEqual(MicSelection.migratedPriority(stored: nil, legacyUID: nil), [])
        XCTAssertEqual(MicSelection.migratedPriority(stored: ["builtin", "usb"], legacyUID: "usb"), ["builtin", "usb"])
    }

    func testPreferencesMigrateLegacyKeyWithoutRemovingIt() {
        let (defaults, name) = scratchDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set("usb", forKey: MicrophonePreferences.legacyUIDKey)

        let prefs = MicrophonePreferences(defaults: defaults)
        XCTAssertEqual(prefs.priority, ["usb"])
        XCTAssertTrue(prefs.avoidBluetooth)
        XCTAssertEqual(defaults.stringArray(forKey: MicrophonePreferences.Key.priority), ["usb"])
        XCTAssertEqual(defaults.string(forKey: MicrophonePreferences.legacyUIDKey), "usb")

        // A second launch reads the stored list, not the legacy key.
        prefs.setPriority(["builtin", "usb"])
        XCTAssertEqual(MicrophonePreferences(defaults: defaults).priority, ["builtin", "usb"])
    }

    func testRestoringLegacyChoiceKeepsListOrder() {
        let (defaults, name) = scratchDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        let prefs = MicrophonePreferences(defaults: defaults)
        prefs.setPriority(["builtin", "usb", "airpods"])

        prefs.applyLegacyChoice("builtin")          // launch restore of the saved top entry
        XCTAssertEqual(prefs.priority, ["builtin", "usb", "airpods"])

        prefs.applyLegacyChoice("airpods")          // new pick from the single-device picker
        XCTAssertEqual(prefs.priority, ["airpods", "builtin", "usb"])
        XCTAssertEqual(defaults.string(forKey: MicrophonePreferences.legacyUIDKey), "airpods")
    }

    func testMoveAddRemove() {
        let (defaults, name) = scratchDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        let prefs = MicrophonePreferences(defaults: defaults)
        prefs.add("a"); prefs.add("b"); prefs.add("a")
        XCTAssertEqual(prefs.priority, ["a", "b"])
        prefs.move("b", by: -1)
        XCTAssertEqual(prefs.priority, ["b", "a"])
        prefs.move("b", by: -1)                    // already first
        XCTAssertEqual(prefs.priority, ["b", "a"])
        prefs.remove("b")
        XCTAssertEqual(prefs.priority, ["a"])
        prefs.avoidBluetooth = false
        XCTAssertFalse(MicrophonePreferences(defaults: defaults).avoidBluetooth)
    }

    private func scratchDefaults() -> (UserDefaults, String) {
        let name = "psyflow.tests.mic.\(UUID().uuidString)"
        return (UserDefaults(suiteName: name)!, name)
    }
}
