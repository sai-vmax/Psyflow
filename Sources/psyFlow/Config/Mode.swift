import Foundation

struct Replacement: Codable {
    var from: String
    var to: String
}

/// A dictation mode, stored as JSON. Any missing key decodes to its default.
struct Mode: Codable {
    var key: String
    var name: String
    var type: String                       // "voice" | "super"
    var language: String                   // "en", "auto", ...
    var voiceModelID: String               // STT model id
    var languageModelID: String            // LLM model id ("" = no cleanup)
    var prompt: String                     // LLM system prompt for cleanup/formatting
    var promptExamples: [String]
    var contextFromClipboard: Bool
    var contextFromSelection: Bool
    var contextFromActiveApplication: Bool
    var contextTemplate: String
    var replacements: [Replacement]
    var vocabulary: [String]
    var diarize: Bool
    var realtimeOutput: Bool
    var translateToEnglish: Bool
    var literalPunctuation: Bool
    var autocapitalizeInsert: Bool
    var smartCleanup: Bool                 // strip filler words (um, uh)
    var commandMode: Bool                  // spoken instruction edits the selected text
    var style: String                      // StylePreset key; "auto" = infer
    var aiTone: Bool                       // match the learned style card via the local LLM
    var activationApps: [String]           // bundle ids that auto-select this mode
    var activationSites: [String]          // URL substrings that auto-select this mode
    var script: String
    var scriptEnabled: Bool
    var version: Int

    init(key: String, name: String) {
        self.key = key; self.name = name
        type = "voice"; language = "en"; voiceModelID = "parakeet-tdt-v3"; languageModelID = ""
        prompt = ""; promptExamples = []
        contextFromClipboard = false; contextFromSelection = false; contextFromActiveApplication = false
        contextTemplate = "Use the copied text as context to complete this task.\n\nCopied text: "
        replacements = []; vocabulary = []
        diarize = false; realtimeOutput = false; translateToEnglish = false
        literalPunctuation = false; autocapitalizeInsert = true; smartCleanup = true; commandMode = false
        style = "auto"; aiTone = false
        activationApps = []; activationSites = []
        script = ""; scriptEnabled = false; version = 1
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func s(_ k: CodingKeys, _ d: String) -> String { (try? c.decode(String.self, forKey: k)) ?? d }
        func b(_ k: CodingKeys, _ d: Bool) -> Bool { (try? c.decode(Bool.self, forKey: k)) ?? d }
        func ss(_ k: CodingKeys) -> [String] { (try? c.decode([String].self, forKey: k)) ?? [] }

        key = s(.key, UUID().uuidString)
        name = s(.name, "Untitled")
        type = s(.type, "voice")
        language = s(.language, "en")
        voiceModelID = s(.voiceModelID, "parakeet-tdt-v3")
        languageModelID = s(.languageModelID, "")
        prompt = s(.prompt, "")
        promptExamples = ss(.promptExamples)
        contextFromClipboard = b(.contextFromClipboard, false)
        contextFromSelection = b(.contextFromSelection, false)
        contextFromActiveApplication = b(.contextFromActiveApplication, false)
        contextTemplate = s(.contextTemplate, "")
        replacements = (try? c.decode([Replacement].self, forKey: .replacements)) ?? []
        vocabulary = ss(.vocabulary)
        diarize = b(.diarize, false)
        realtimeOutput = b(.realtimeOutput, false)
        translateToEnglish = b(.translateToEnglish, false)
        literalPunctuation = b(.literalPunctuation, false)
        autocapitalizeInsert = b(.autocapitalizeInsert, true)
        smartCleanup = b(.smartCleanup, true)
        commandMode = b(.commandMode, false)
        style = s(.style, "auto")
        aiTone = b(.aiTone, false)
        activationApps = ss(.activationApps)
        activationSites = ss(.activationSites)
        script = s(.script, "")
        scriptEnabled = b(.scriptEnabled, false)
        version = (try? c.decode(Int.self, forKey: .version)) ?? 1
    }

    /// Specificity score for the current context, or nil if this mode doesn't match. A URL match
    /// outscores an app match.
    ///
    /// Site and app triggers are OR'd, so a mode listing mail.google.com activates for that site in
    /// any browser, even one missing from its app list.
    func activationScore(appBundleID: String?, url: String?) -> Int? {
        if activationSites.isEmpty && activationApps.isEmpty { return nil }   // manual selection only
        var score = 0
        var matched = false
        if !activationSites.isEmpty, let url = url?.lowercased(),
           activationSites.contains(where: { url.contains($0.lowercased()) }) { score += 100; matched = true }
        if !activationApps.isEmpty, let app = appBundleID,
           activationApps.contains(app) { score += 10; matched = true }
        return matched ? score : nil
    }
}
