import Foundation

/// The setup steps, in order. Raw values are stored, so rename with care.
enum OnboardingStep: String, CaseIterable, Comparable {
    case welcome, permissions, models, importData, usage, leaderboard, done

    static func < (a: Self, b: Self) -> Bool { a.index < b.index }

    var index: Int { Self.allCases.firstIndex(of: self)! }
}

/// What to do about onboarding at launch.
enum OnboardingLaunch: Equatable {
    case none
    /// An existing user with data and both permissions. Record setup as done and stay out of the way.
    case markCompleted
    /// `repair` means setup was done before but a permission went missing: only the Permissions step.
    case show(OnboardingStep, repair: Bool)

    static func decide(completed: Bool, micGranted: Bool, axGranted: Bool,
                       hasExistingData: Bool, savedStep: OnboardingStep?) -> OnboardingLaunch {
        let permissionsOK = micGranted && axGranted
        if completed { return permissionsOK ? .none : .show(.permissions, repair: true) }
        if permissionsOK && hasExistingData { return .markCompleted }
        var start = savedStep ?? .welcome
        if !permissionsOK && start > .permissions { start = .permissions }
        return .show(start, repair: false)
    }
}

/// Counts from the Import step, for the summary.
struct ImportTally: Equatable {
    var terms = 0
    var replacements = 0
    var snippets = 0

    var isEmpty: Bool { terms + replacements + snippets == 0 }

    var summary: String {
        typealias P = DictationImporter.ImportPreview
        var parts: [String] = []
        if terms > 0 { parts.append(P.count(terms, "term")) }
        if replacements > 0 { parts.append(P.count(replacements, "replacement")) }
        if snippets > 0 { parts.append(P.count(snippets, "snippet")) }
        return parts.joined(separator: ", ")
    }

    mutating func add(_ r: DictationImporter.ImportResult) {
        terms += r.addedTerms; replacements += r.addedReplacements; snippets += r.addedSnippets
    }
}

/// Where the person is in setup, kept in UserDefaults so quitting mid-way resumes at the same step.
struct OnboardingProgress {
    enum Keys {
        static let completed = "onboarding.completed"
        static let step = "onboarding.step"
        static let importedTerms = "onboarding.imported.terms"
        static let importedReplacements = "onboarding.imported.replacements"
        static let importedSnippets = "onboarding.imported.snippets"
        static let skippedCleanup = "onboarding.skippedCleanup"
    }

    let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    var completed: Bool { defaults.bool(forKey: Keys.completed) }

    var savedStep: OnboardingStep? {
        get { defaults.string(forKey: Keys.step).flatMap(OnboardingStep.init(rawValue:)) }
        nonmutating set { defaults.set(newValue?.rawValue, forKey: Keys.step) }
    }

    var imported: ImportTally {
        get {
            ImportTally(terms: defaults.integer(forKey: Keys.importedTerms),
                        replacements: defaults.integer(forKey: Keys.importedReplacements),
                        snippets: defaults.integer(forKey: Keys.importedSnippets))
        }
        nonmutating set {
            defaults.set(newValue.terms, forKey: Keys.importedTerms)
            defaults.set(newValue.replacements, forKey: Keys.importedReplacements)
            defaults.set(newValue.snippets, forKey: Keys.importedSnippets)
        }
    }

    var skippedCleanup: Bool {
        get { defaults.bool(forKey: Keys.skippedCleanup) }
        nonmutating set { defaults.set(newValue, forKey: Keys.skippedCleanup) }
    }

    /// Starting over from the menu: back to Welcome with no tallies from last time.
    func restart() {
        savedStep = .welcome
        imported = ImportTally()
        skippedCleanup = false
    }

    func markCompleted() {
        defaults.set(true, forKey: Keys.completed)
        defaults.removeObject(forKey: Keys.step)
    }
}

/// Where the speech model is, as the Models step shows it.
enum SpeechModelState: Equatable {
    case downloading, loading, ready, failed

    /// `lastStatus` is the transcriber's most recent status line; `cached` is whether its files are
    /// already on disk.
    static func derive(ready: Bool, lastStatus: String?, cached: Bool) -> SpeechModelState {
        if ready { return .ready }
        if let s = lastStatus?.lowercased(), s.contains("failed") { return .failed }
        return cached ? .loading : .downloading
    }
}

extension OnboardingStep {
    /// Whether Continue is allowed on this step. The speech model gates Models; a failed load
    /// doesn't block, since dictation retries it on first use.
    func canContinue(micGranted: Bool, axGranted: Bool, speech: SpeechModelState) -> Bool {
        switch self {
        case .permissions: return micGranted && axGranted
        case .models: return speech == .ready || speech == .failed
        default: return true
        }
    }
}
