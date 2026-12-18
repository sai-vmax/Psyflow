import Foundation

/// Dev tool: `psyFlow --probe <modeKey> "text" [hint]`. Runs the text pipeline for a mode, without
/// mic capture or insertion, and prints each stage with visible line-break markers. Uses the
/// installed modes, global dictionary and llama server.
enum Probe {
    static func runAndExit(modeKey: String, text: String, hint explicitHint: String?) -> Never {
        func awaitSync<T>(_ op: @escaping () async -> T) -> T {
            let sem = DispatchSemaphore(value: 0)
            var result: T!
            Task.detached { result = await op(); sem.signal() }
            sem.wait()
            return result
        }

        let modes = ModeStore()
        guard let mode = modes.mode(forKey: modeKey) else {
            print("unknown mode '\(modeKey)' — available: \(modes.modes.map { $0.key }.joined(separator: ", "))")
            exit(2)
        }
        let globals = GlobalSettings()
        let effective = DictationController.effectiveMode(mode, globals: globals)
        // Default to the hint AppCatalog would give in the mode's usual app.
        let hint = explicitHint ?? (modeKey == "email" ? "email" : nil)

        print("mode='\(mode.name)' style=\(mode.style) aiTone=\(mode.aiTone) hint=\(hint ?? "-") prompt=\(mode.prompt.isEmpty ? "no" : "yes")")
        print("input   : \(visible(text))")

        var out = awaitSync { await BasicCleanup().process(text, mode: effective, context: nil, hint: hint) }
        print("cleanup : \(visible(out))")

        // Same order as the live pipeline. A whole-utterance trigger expands verbatim (or opens its
        // link) and skips the LLM and style stages.
        if let snip = SnippetMatcher.wholeMatch(out, snippets: globals.snippets) {
            if let url = SnippetMatcher.urlToOpen(snip) {
                print("snippet : whole-utterance '\(snip.trigger)' → would open \(url.absoluteString)")
                exit(0)
            }
            out = snip.replacement
            print("snippet : whole-utterance '\(snip.trigger)' → verbatim expansion")
            print("final   : \(visible(out))")
            print("―――― rendered ――――")
            print(out)
            exit(0)
        }
        let expanded = SnippetMatcher.expandInline(out, snippets: globals.snippets)
        if expanded != out {
            out = expanded
            print("snippet : inline expansion → \(visible(out))")
        } else if SnippetMatcher.expandInline(out, snippets: globals.snippets, maxExtraTokens: nil) != out {
            print("snippet : trigger inside a longer dictation — left as spoken")
        }

        if !mode.prompt.isEmpty || mode.translateToEnglish {
            guard let llm = LlamaCppCleanup.makeDefault() else {
                print("(LLM not installed — prompt stage skipped)"); exit(1)
            }
            out = awaitSync { await llm.process(out, mode: effective, context: nil, hint: hint) }
            llm.server.shutdown()   // don't leave a server running after the tool exits
            print("LLM     : \(visible(out))")
        }

        let preset: StylePreset = mode.commandMode ? .verbatim : StyleEngine.preset(for: mode)
        out = StyleEngine.apply(out, rules: StyleEngine.rules(preset: preset, card: nil),
                                vocabulary: effective.vocabulary)
        print("final   : \(visible(out))")
        print("―――― rendered ――――")
        print(out)
        exit(0)
    }

    /// Quotes the string and replaces line breaks with ⏎.
    private static func visible(_ s: String) -> String {
        "\"" + s.replacingOccurrences(of: "\n", with: "⏎") + "\""
    }
}
