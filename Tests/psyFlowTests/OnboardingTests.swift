import XCTest
@testable import psyFlow

final class OnboardingTests: XCTestCase {
    private var defaults: UserDefaults!
    private var suite: String!

    override func setUp() {
        suite = "psyflow.tests.onboarding.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
    }

    private func decide(completed: Bool = false, mic: Bool = true, ax: Bool = true,
                        data: Bool = false, saved: OnboardingStep? = nil) -> OnboardingLaunch {
        OnboardingLaunch.decide(completed: completed, micGranted: mic, axGranted: ax,
                                hasExistingData: data, savedStep: saved)
    }

    // MARK: Show or skip

    func testFirstLaunchShowsWelcome() {
        XCTAssertEqual(decide(mic: false, ax: false), .show(.welcome, repair: false))
        // Permissions already granted but nothing else: still a first run.
        XCTAssertEqual(decide(), .show(.welcome, repair: false))
    }

    func testCompletedWithPermissionsStaysHidden() {
        XCTAssertEqual(decide(completed: true), .none)
        XCTAssertEqual(decide(completed: true, data: true), .none)
    }

    func testCompletedButPermissionMissingRepairsPermissions() {
        XCTAssertEqual(decide(completed: true, mic: false), .show(.permissions, repair: true))
        XCTAssertEqual(decide(completed: true, ax: false), .show(.permissions, repair: true))
    }

    func testExistingUserWithDataAndPermissionsIsMarkedDone() {
        XCTAssertEqual(decide(data: true), .markCompleted)
        XCTAssertEqual(decide(data: true, saved: .models), .markCompleted)
    }

    func testExistingUserMissingPermissionGoesThroughSetup() {
        XCTAssertEqual(decide(ax: false, data: true), .show(.welcome, repair: false))
        XCTAssertEqual(decide(mic: false, data: true, saved: .usage), .show(.permissions, repair: false))
    }

    func testResumesAtSavedStep() {
        for step in OnboardingStep.allCases {
            XCTAssertEqual(decide(saved: step), .show(step, repair: false), step.rawValue)
        }
    }

    func testResumePastPermissionsFallsBackWhenOneIsMissing() {
        XCTAssertEqual(decide(ax: false, saved: .leaderboard), .show(.permissions, repair: false))
        XCTAssertEqual(decide(mic: false, saved: .done), .show(.permissions, repair: false))
        XCTAssertEqual(decide(mic: false, saved: .permissions), .show(.permissions, repair: false))
        XCTAssertEqual(decide(mic: false, saved: .welcome), .show(.welcome, repair: false))
    }

    // MARK: Progress

    func testStepRoundTrips() {
        let p = OnboardingProgress(defaults: defaults)
        XCTAssertNil(p.savedStep)
        p.savedStep = .importData
        XCTAssertEqual(OnboardingProgress(defaults: defaults).savedStep, .importData)
    }

    func testUnknownSavedStepIsIgnored() {
        defaults.set("tutorial", forKey: OnboardingProgress.Keys.step)
        XCTAssertNil(OnboardingProgress(defaults: defaults).savedStep)
    }

    func testMarkCompletedClearsStep() {
        let p = OnboardingProgress(defaults: defaults)
        p.savedStep = .done
        p.markCompleted()
        XCTAssertTrue(p.completed)
        XCTAssertTrue(defaults.bool(forKey: "onboarding.completed"))
        XCTAssertNil(p.savedStep)
    }

    func testRestartClearsTalliesAndGoesToWelcome() {
        let p = OnboardingProgress(defaults: defaults)
        p.imported = ImportTally(terms: 3, replacements: 1, snippets: 0)
        p.skippedCleanup = true
        p.savedStep = .usage
        p.restart()
        XCTAssertEqual(p.savedStep, .welcome)
        XCTAssertTrue(p.imported.isEmpty)
        XCTAssertFalse(p.skippedCleanup)
    }

    func testImportTallyPersistsAndSummarizes() {
        let p = OnboardingProgress(defaults: defaults)
        var t = ImportTally()
        t.add(DictationImporter.ImportResult(addedTerms: 12, addedReplacements: 1, addedSnippets: 0, skipped: 4))
        t.add(DictationImporter.ImportResult(addedTerms: 1, addedReplacements: 0, addedSnippets: 2, skipped: 0))
        p.imported = t
        XCTAssertEqual(OnboardingProgress(defaults: defaults).imported, ImportTally(terms: 13, replacements: 1, snippets: 2))
        XCTAssertEqual(t.summary, "13 terms, 1 replacement, 2 snippets")
        XCTAssertEqual(ImportTally().summary, "")
    }

    // MARK: Steps

    func testStepOrder() {
        XCTAssertEqual(OnboardingStep.allCases,
                       [.welcome, .permissions, .models, .importData, .usage, .leaderboard, .done])
        XCTAssertLessThan(OnboardingStep.welcome, .permissions)
        XCTAssertGreaterThan(OnboardingStep.done, .leaderboard)
    }

    func testContinueGates() {
        XCTAssertFalse(OnboardingStep.permissions.canContinue(micGranted: true, axGranted: false, speech: .ready))
        XCTAssertFalse(OnboardingStep.permissions.canContinue(micGranted: false, axGranted: true, speech: .ready))
        XCTAssertTrue(OnboardingStep.permissions.canContinue(micGranted: true, axGranted: true, speech: .downloading))

        XCTAssertFalse(OnboardingStep.models.canContinue(micGranted: true, axGranted: true, speech: .downloading))
        XCTAssertFalse(OnboardingStep.models.canContinue(micGranted: true, axGranted: true, speech: .loading))
        XCTAssertTrue(OnboardingStep.models.canContinue(micGranted: true, axGranted: true, speech: .ready))
        XCTAssertTrue(OnboardingStep.models.canContinue(micGranted: true, axGranted: true, speech: .failed))

        for step in [OnboardingStep.welcome, .importData, .usage, .leaderboard, .done] {
            XCTAssertTrue(step.canContinue(micGranted: false, axGranted: false, speech: .downloading), step.rawValue)
        }
    }

    func testSpeechState() {
        XCTAssertEqual(SpeechModelState.derive(ready: true, lastStatus: "Speech engine failed to load", cached: false), .ready)
        XCTAssertEqual(SpeechModelState.derive(ready: false, lastStatus: "Speech engine failed to load — see psyflow.log",
                                               cached: true), .failed)
        XCTAssertEqual(SpeechModelState.derive(ready: false, lastStatus: "Downloading speech model (first run)…",
                                               cached: false), .downloading)
        XCTAssertEqual(SpeechModelState.derive(ready: false, lastStatus: nil, cached: true), .loading)
    }
}
