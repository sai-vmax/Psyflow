import AppKit
import CoreAudio

/// Runs one dictation end to end: detect context, record, transcribe, clean up, insert, log stats.
final class DictationController {
    enum State { case idle, recording, processing }

    /// Preferred input device (nil = system default). Persisted by device UID because the raw
    /// `AudioDeviceID` changes across replug and reboot.
    private static let micUIDKey = "preferredMicUID"
    var preferredMicID: AudioDeviceID? {
        get { recorder.preferredDeviceID }
        set {
            recorder.preferredDeviceID = newValue
            if let id = newValue, let uid = MicrophoneManager.deviceUID(id) {
                UserDefaults.standard.set(uid, forKey: Self.micUIDKey)
            } else {
                UserDefaults.standard.removeObject(forKey: Self.micUIDKey)
            }
        }
    }

    /// Restores the saved mic by UID. If it isn't connected, the system default is used and the
    /// saved UID is kept so the device is picked again when it returns.
    func restorePreferredMic() {
        guard let uid = UserDefaults.standard.string(forKey: Self.micUIDKey) else { return }
        if let id = MicrophoneManager.deviceID(forUID: uid) {
            recorder.preferredDeviceID = id   // bypass the setter so the saved UID isn't rewritten
            Log.info("restored saved input device (UID match)")
        } else {
            Log.info("saved input device not connected — using system default until it returns")
        }
    }

    var pauseMediaEnabled: Bool {
        get { media.enabled }
        set { media.enabled = newValue }
    }

    private let recorder = AudioRecorder()
    private let context = ContextDetector()
    private let inserter = TextInserter()
    private let media = MediaController()
    let modes = ModeStore()
    let stats = StatsStore()
    let globalSettings = GlobalSettings()   // app-wide dictionary, merged into every profile
    let styleCards = StyleCardStore()
    var onStyleLearned: ((Int) -> Void)?    // called on main after a style rebuild

    var transcriber: Transcriber = StubTranscriber()
    var cleanup: Cleanup = BasicCleanup()
    var llmCleanup: Cleanup?            // optional LLM stage that runs after BasicCleanup

    private(set) var state: State = .idle
    var onStateChange: ((State) -> Void)?
    var onLevel: ((Float) -> Void)?     // mic level 0...1 while recording
    var onAccepted: (() -> Void)?       // called after text is inserted
    var onDictationLogged: (() -> Void)?   // called on main after a record is saved
    var onNotice: ((String) -> Void)?      // short message for the menu bar or HUD, on main

    private var activeMode = Mode(key: "default", name: "Default")
    private var activeContext = DictationContext()
    /// Bumped by cancel(). The processing Task checks it before inserting so a cancelled dictation
    /// never types its result. Main thread only.
    private var generation = 0

    /// Watchdog for a hung STT or LLM call. Long enough to cover a long dictation plus the first
    /// model load. Main thread only.
    var processingTimeoutSeconds: TimeInterval = 120
    private var processingTimeout: DispatchWorkItem?

    init() {
        recorder.onLevel = { [weak self] level in self?.onLevel?(level) }
    }

    // MARK: Hotkey entry points

    func startRecording() {
        guard state == .idle else { return }
        // Capture context now; the front app may change before processing finishes.
        activeContext = context.current()
        activeMode = modes.activeMode(appBundleID: activeContext.appBundleID, url: activeContext.url)
        if activeMode.commandMode || activeMode.contextFromSelection {
            activeContext.selection = context.selectedText()
        }
        Log.info("mode='\(activeMode.name)' app=\(activeContext.appName ?? "?") url=\(activeContext.url ?? "-") cmd=\(activeMode.commandMode) sel=\(activeContext.selection?.count ?? 0)")
        // Code mode: identifiers on screen, so "get user by id" can come out as getUserById.
        if activeMode.key == "code", !SecureMode.isOn() {
            activeContext.codeIdentifiers = CodeDictation.identifiers(in: context.focusedText() ?? "")
            Log.info("code: \(activeContext.codeIdentifiers.count) identifier(s) on screen")
        }
        // Load the cleanup model while the person talks when this dictation may use it.
        if let llama = llmCleanup as? LlamaCppCleanup,
           Self.willUseLLM(mode: activeMode, level: GlobalSettings.cleanupLevel()) {
            llama.prewarm()
        }

        media.pauseForDictation()
        do {
            try recorder.start()
            setState(.recording)
            SoundEffects.shared.recordingStarted()
        } catch {
            Log.error("recorder start failed: \(error.localizedDescription)")
            media.resumeAfterDictation()
        }
    }

    func stopAndProcess() {
        guard state == .recording else { return }
        let (samples, duration) = recorder.stop()
        SoundEffects.shared.recordingStopped()
        setState(.processing)
        let gen = generation   // cancel() bumps this to invalidate the in-flight result
        let processStart = DispatchTime.now()
        scheduleProcessingTimeout(gen: gen)
        // StyleCardStore is main-only, so snapshot what the off-main Task needs here.
        let stylePreset = StyleEngine.preset(for: activeMode)
        let styleCard = styleCards.card(for: activeMode.key)
        let snippets = globalSettings.snippets
        let cleanupLevel = globalSettings.cleanupLevel
        let sendItEnabled = globalSettings.sendItCommand
        let autoEnter = globalSettings.autoEnter
        let chatApp = stylePreset == .casual || stylePreset == .teamChat
        let commandMode = activeMode.commandMode

        Task { [weak self] in
            guard let self else { return }
            var finalText: String?
            var processing = 0.0
            var audioRelPath: String?
            var openTarget: URL?     // set by an "open as link" snippet; opened instead of inserted
            var snippetExpansion = false
            var sendIt = false
            var original: String?    // text before the LLM pass, kept only when the LLM changed it
            var adjustable = false   // fit spacing and capitals to the text before the cursor
            var vocabulary: [String] = []

            let usable = Self.hasUsableAudio(sampleCount: samples.count)
            let silent = usable && SilenceCheck.isSilent(samples)
            if usable, !silent {
                do {
                    // Merge globals first so they also drive the speech model's clean/verbatim choice.
                    let effective = self.effectiveMode(self.activeMode)
                    vocabulary = effective.vocabulary
                    let sttStart = DispatchTime.now()
                    let result = try await self.transcriber.transcribe(samples: samples, mode: effective)
                    UsageCounters.shared.latency(.stt, since: sttStart)
                    processing = result.processingTime
                    var text = await self.cleanup.process(result.text, mode: effective,
                                                          context: nil, hint: self.activeContext.formatHint)

                    // A whole-utterance trigger expands verbatim (or opens its URL) and skips the
                    // LLM and style stages so templates are never reworded. Inline triggers expand
                    // in place and continue through the pipeline. In command mode the expansion
                    // becomes the instruction applied to the selection.
                    var snippetVerbatim = false
                    if let snip = SnippetMatcher.wholeMatch(text, snippets: snippets) {
                        snippetExpansion = true
                        UsageCounters.shared.count(.snippetExpanded)
                        if !self.activeMode.commandMode, let url = SnippetMatcher.urlToOpen(snip) {
                            openTarget = url
                            text = ""
                        } else {
                            text = snip.replacement
                        }
                        snippetVerbatim = true
                        Log.info("snippet: whole-utterance '\(snip.trigger)'\(openTarget != nil ? " → open link" : "")")
                    } else {
                        let expanded = SnippetMatcher.expandInline(text, snippets: snippets)
                        if expanded != text {
                            Log.info("snippet: inline expansion")
                            UsageCounters.shared.count(.snippetExpanded)
                            text = expanded
                        } else if SnippetMatcher.expandInline(text, snippets: snippets,
                                                              maxExtraTokens: nil) != text {
                            Log.info("snippet: trigger inside a longer dictation — left as spoken")
                        }
                    }

                    // Taken off before the LLM so the model never sees or rewords it.
                    if sendItEnabled, !snippetVerbatim, !self.activeMode.commandMode,
                       let stripped = SendItCommand.strip(text) {
                        text = stripped
                        sendIt = true
                        UsageCounters.shared.count(.sendIt)
                        Log.info("send-it: Return after insert")
                    }

                    adjustable = effective.smartCleanup && !snippetVerbatim && !self.activeMode.commandMode
                    if adjustable { CommonWords.warmUp() }   // loads the word list off the main thread

                    let beforeLLM = text
                    let llmStart = DispatchTime.now()
                    var llmUsed = false
                    let llmEligible = !snippetVerbatim && !text.isEmpty
                    if self.activeMode.commandMode,
                       let llama = self.llmCleanup as? LlamaCppCleanup, llama.isReady,
                       let selection = self.activeContext.selection, !selection.isEmpty {
                        // Command mode: the transcript is an instruction for editing the selection.
                        llmUsed = true; UsageCounters.shared.count(.commandMode)
                        if let edited = await llama.command(instruction: text, selection: selection) {
                            text = edited
                        }
                    } else if llmEligible, let llm = self.llmCleanup, llm.isReady,
                              (!self.activeMode.prompt.isEmpty || self.activeMode.translateToEnglish) {
                        // Prompt-driven LLM pass. The merged mode carries the dictionary so the
                        // model keeps its spellings.
                        llmUsed = true
                        if self.activeContext.formatHint == "email" { UsageCounters.shared.count(.emailFormat) }
                        if self.activeMode.translateToEnglish { UsageCounters.shared.count(.translate) }
                        let input = text, mode = effective
                        let selection = self.activeContext.selection, hint = self.activeContext.formatHint
                        let budget = LLMBudget.prompt(words: Self.wordCount(input))
                        let r = await withDeadline(seconds: budget) {
                            await llm.process(input, mode: mode, context: selection, hint: hint)
                        }
                        if let out = r.value { text = out } else if r.timedOut { Self.overBudget("prompt", budget) }
                    } else if llmEligible, effective.aiTone, let card = styleCard, !card.examples.isEmpty,
                              let llama = self.llmCleanup as? LlamaCppCleanup, llama.isReady {
                        // Opt-in tone pass: adjusts casing and punctuation using past dictations in
                        // this context as few-shot examples. Replaces the flow pass below.
                        llmUsed = true; UsageCounters.shared.count(.styleMatchPass)
                        let input = text, vocab = effective.vocabulary
                        let budget = LLMBudget.tone(words: Self.wordCount(input))
                        let r = await withDeadline(seconds: budget) {
                            await llama.styleClean(input, examples: card.examples, vocabulary: vocab)
                        }
                        if let toned = r.value { text = toned } else if r.timedOut { Self.overBudget("tone", budget) }
                    } else if llmEligible, effective.smartCleanup,
                              cleanupLevel.runsFlowPass(cueSpoken: SelfCorrection.hasCue(text)),
                              let llama = self.llmCleanup as? LlamaCppCleanup, llama.isReady {
                        // LLM pass that resolves spoken self-corrections. Heavy runs it on every
                        // dictation, Standard only when a correction cue was spoken, so plain
                        // dictation stays instant.
                        llmUsed = true; UsageCounters.shared.count(.selfCorrectionPass)
                        let input = text, vocab = effective.vocabulary
                        let budget = LLMBudget.selfCorrection(words: Self.wordCount(input))
                        let r = await withDeadline(seconds: budget) { await llama.flowClean(input, vocabulary: vocab) }
                        if let cleaned = r.value { text = cleaned } else if r.timedOut { Self.overBudget("self-correction", budget) }
                    }
                    if llmUsed { UsageCounters.shared.latency(.llm, since: llmStart) }
                    // Command-mode output replaces a selection, so there is no earlier text to restore.
                    if !self.activeMode.commandMode, text != beforeLLM { original = beforeLLM }

                    // Style rules run last so they also normalize LLM output. Skipped for verbatim
                    // snippets and for command-mode edits, which rewrite a document rather than a
                    // message. With smartCleanup off, trailing periods are left as spoken.
                    if !snippetVerbatim, !self.activeMode.commandMode {
                        var rules = StyleEngine.rules(preset: stylePreset, card: styleCard)
                        if !effective.smartCleanup { rules.dropTrailingPeriod = false }
                        text = StyleEngine.apply(text, rules: rules, vocabulary: effective.vocabulary)
                        original = original.map { StyleEngine.apply($0, rules: rules, vocabulary: effective.vocabulary) }
                    }

                    // Optional per-mode script; may replace the text.
                    if openTarget == nil, !text.isEmpty,
                       self.activeMode.scriptEnabled, !self.activeMode.script.isEmpty,
                       let scripted = await self.runModeScript(self.activeMode.script, text: text), !scripted.isEmpty {
                        text = scripted
                    }

                    if self.activeMode.key == "code", !text.isEmpty, openTarget == nil {
                        text = CodeDictation.apply(text, identifiers: self.activeContext.codeIdentifiers)
                    }

                    finalText = text
                    if !text.isEmpty, GlobalSettings.saveRecordings() { audioRelPath = self.saveRecording(samples) }
                } catch {
                    Log.error("transcription failed: \(error.localizedDescription)")
                    UsageCounters.shared.count(.sttError)
                }
            } else if silent {
                Log.warn("recording is silent (\(samples.count / 16) ms with no signal) — not transcribing")
            } else if !samples.isEmpty {
                Log.info("recording too short after trim (\(samples.count / 16) ms < 300 ms) — nothing to transcribe")
            }

            let textToInsert = finalText
            let pt = processing
            let savedPath = audioRelPath
            let urlTarget = openTarget
            let wasSnippet = snippetExpansion
            let pressReturn = !commandMode && GlobalSettings.shouldPressEnter(sendIt: sendIt, autoEnter: autoEnter,
                                                                             chatApp: chatApp)
            let originalText = original
            let fitToCursor = adjustable
            let vocab = vocabulary
            await MainActor.run {
                // Cancelled or timed out meanwhile; cancel() has already restored media and state.
                guard self.generation == gen, self.state == .processing else {
                    Log.info("dictation cancelled during processing — discarding result")
                    return
                }
                self.cancelProcessingTimeout()
                var accepted = false
                var notice: String?
                if let urlTarget {
                    NSWorkspace.shared.open(urlTarget)
                    Log.info("snippet: opened \(urlTarget.absoluteString)")
                    self.logStats(urlTarget.absoluteString, audio: duration, processing: pt, audioPath: nil,
                                  isSnippet: true)
                    accepted = true
                } else if let textToInsert, !textToInsert.isEmpty || pressReturn {
                    if GlobalSettings.logDictatedText() {
                        Log.info("transcribed → \"\(String(textToInsert.prefix(120)))\"")
                    } else {
                        Log.info("transcribed → \(textToInsert.count) characters (text not logged)")
                    }
                    let chatty = (self.activeContext.formatHint ?? "").contains("chat")
                        || ["imessage", "slack"].contains(self.activeMode.key)
                    let delivery = self.deliver(textToInsert, fitToCursor: fitToCursor, vocabulary: vocab,
                                                chatty: chatty, pressReturn: pressReturn)
                    notice = delivery.notice
                    if !textToInsert.isEmpty {
                        UsageCounters.shared.count(delivery.inserted != nil ? .inserted : .copiedNoField)
                        UsageCounters.shared.latency(.total, since: processStart)
                    }
                    if !textToInsert.isEmpty {
                        self.lastDictation = LastDictation(
                            text: textToInsert, inserted: delivery.inserted, original: originalText,
                            originalInserted: originalText.map {
                                fitToCursor ? CursorAdjust.adjust($0, before: delivery.before, vocabulary: vocab) : $0
                            },
                            fitToCursor: fitToCursor, vocabulary: vocab)
                        self.logStats(textToInsert, audio: duration, processing: pt, audioPath: savedPath,
                                      isSnippet: wasSnippet)
                        self.maybeLearnStyle()
                    }
                    SoundEffects.shared.dictationInserted()
                    accepted = true
                } else {
                    Log.warn("no text produced (empty audio or transcription)")
                    SoundEffects.shared.dictationEmpty()
                    UsageCounters.shared.count(silent ? .silentMic : (usable ? .empty : .tooShort))
                    if silent { notice = "No sound from \(Self.currentMicName()). Check the microphone in Settings." }
                }
                self.media.resumeAfterDictation()
                self.setState(.idle)
                // Enqueued after the .idle state callback so the success indicator isn't overwritten.
                if accepted { let cb = self.onAccepted; DispatchQueue.main.async { cb?() } }
                if let notice { self.post(notice) }
            }
        }
    }

    // MARK: Delivery

    /// What the last dictation inserted, for "Paste Last Dictation" and "Undo AI Edit". Main thread.
    private struct LastDictation {
        var text: String               // final text, before fitting it to the cursor
        var inserted: String?          // what went into the field; nil when it went to the clipboard
        var original: String?          // text before the LLM pass, when the LLM changed it
        var originalInserted: String?  // `original` fitted to the same cursor position
        var fitToCursor: Bool
        var vocabulary: [String]
    }
    private var lastDictation: LastDictation?

    private struct Delivery {
        var inserted: String?
        var before: String?    // text that was before the cursor, when it could be read
        var notice: String?
    }

    /// Whether a dictation in `mode` may run an AI pass, so the model should start loading at key
    /// press. Standard counts: a spoken correction ("wait, no") needs the model, and a cold start
    /// after release would blow the self-correction budget.
    static func willUseLLM(mode: Mode, level: CleanupLevel) -> Bool {
        mode.commandMode || mode.aiTone || !mode.prompt.isEmpty || mode.translateToEnglish
            || level == .standard || level == .heavy
    }

    static func wordCount(_ text: String) -> Int {
        text.split { $0 == " " || $0 == "\n" }.count
    }

    /// An AI pass ran past its budget: the instant text goes in instead.
    static func overBudget(_ pass: String, _ budget: Double) {
        Log.info(String(format: "%@ pass over its %.1f s budget — using the instant text", pass, budget))
        UsageCounters.shared.count(.llmFallback)
    }

    /// Inserts at the cursor, or copies to the clipboard when no text field has focus. Main thread.
    private func deliver(_ text: String, fitToCursor: Bool, vocabulary: [String],
                         chatty: Bool, pressReturn: Bool) -> Delivery {
        if inserter.focusedFieldState() == .notEditable {
            guard !text.isEmpty else { return Delivery() }
            guard GlobalSettings.useClipboard() else {
                Log.info("no text field focused — clipboard off, nothing inserted")
                return Delivery(notice: "Nothing inserted — no text field was focused, and the clipboard is off.")
            }
            inserter.copyToClipboard(text)
            UsageCounters.shared.insert(.clipboard)
            Log.info("no text field focused — copied to clipboard")
            return Delivery(notice: "Copied to clipboard — no text field was focused.")
        }
        if inserter.isRemoteClientFront(), !text.isEmpty, !GlobalSettings.useClipboard() {
            Log.info("remote-desktop window — clipboard off, nothing inserted")
            return Delivery(notice: "Nothing inserted — remote-desktop windows need the clipboard, and it's off.")
        }
        var out = text
        var before: String?
        if fitToCursor, !text.isEmpty {
            before = inserter.textBeforeCursor()
            out = CursorAdjust.adjust(text, before: before, vocabulary: vocabulary)
        }
        inserter.insert(out, chatNewlines: chatty && out.contains("\n"), pressReturn: pressReturn)
        return Delivery(inserted: out, before: before)
    }

    /// Inserts the most recent dictation again at the cursor. Falls back to History after a relaunch.
    func pasteLastDictation() {
        guard state == .idle else { return }
        var last = lastDictation
        // Opened-link snippets are logged with no audio; skip them.
        if last == nil, let text = stats.records.last(where: {
            $0.text?.isEmpty == false && !($0.snippet == true && $0.audioPath == nil)
        })?.text {
            last = LastDictation(text: text, fitToCursor: globalSettings.smartCleanup,
                                 vocabulary: globalSettings.vocabulary)
        }
        guard var last else { post("Nothing dictated yet."); return }
        UsageCounters.shared.count(.pasteLast)
        let chatty = last.text.contains("\n") && (context.current().formatHint ?? "").contains("chat")
        let delivery = deliver(last.text, fitToCursor: last.fitToCursor, vocabulary: last.vocabulary,
                               chatty: chatty, pressReturn: false)
        last.inserted = delivery.inserted
        last.originalInserted = last.original.map {
            last.fitToCursor ? CursorAdjust.adjust($0, before: delivery.before, vocabulary: last.vocabulary) : $0
        }
        lastDictation = last
        Log.info("pasted last dictation (\(last.text.count) chars)")
        if let n = delivery.notice { post(n) }
    }

    /// Whether the last dictation has an LLM edit that `undoAIEdit` can revert. For menu validation.
    var canUndoAIEdit: Bool { lastDictation?.original != nil }

    /// Puts back the last dictation as it was before the LLM pass. Replaces it in place when the
    /// field still ends with it at the cursor; otherwise copies the original to the clipboard.
    func undoAIEdit() {
        guard state == .idle else { return }
        guard var last = lastDictation, let original = last.original else {
            post("The last dictation wasn't changed by AI.")
            return
        }
        UsageCounters.shared.count(.undoAIEdit)
        if let inserted = last.inserted, let replacement = last.originalInserted,
           inserter.replaceBeforeCursor(inserted, with: replacement) {
            Log.info("undid AI edit in place")
            last.inserted = replacement
        } else if GlobalSettings.useClipboard() {
            inserter.copyToClipboard(original)
            Log.info("undo AI edit: couldn't confirm the text at the cursor — copied original")
            post("Original text copied to clipboard.")
            last.inserted = nil
        } else {
            Log.info("undo AI edit: couldn't confirm the text at the cursor — clipboard off")
            post("Couldn't undo in place, and the clipboard is off.")
            return
        }
        last.text = original
        last.original = nil
        last.originalInserted = nil
        lastDictation = last
    }

    private func post(_ notice: String) {
        Log.info("notice: \(notice)")
        let cb = onNotice
        DispatchQueue.main.async { cb?(notice) }
    }

    /// Name of the input the recorder picks, for messages.
    private static func currentMicName() -> String {
        if let pick = MicrophoneManager.resolveInput() { return pick.device.name }
        if let id = MicrophoneManager.defaultInputID(),
           let dev = MicrophoneManager.currentInputDevices().first(where: { $0.id == id }) { return dev.name }
        return "the microphone"
    }

    func cancel() {
        if state != .idle { UsageCounters.shared.count(.cancelled) }
        generation &+= 1
        cancelProcessingTimeout()
        if state == .recording { recorder.stop() }
        media.resumeAfterDictation()
        setState(.idle)
        Log.info("dictation cancelled")
    }

    /// If still processing dictation `gen` when this fires, return to idle and invalidate the
    /// in-flight Task so a late result can't insert.
    private func scheduleProcessingTimeout(gen: Int) {
        processingTimeout?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self, self.generation == gen, self.state == .processing else { return }
            Log.error("processing timed out after \(Int(self.processingTimeoutSeconds))s — recovering to idle; late result will be discarded")
            self.generation &+= 1
            self.processingTimeout = nil
            self.media.resumeAfterDictation()
            self.setState(.idle)
            SoundEffects.shared.dictationEmpty()
        }
        processingTimeout = item
        DispatchQueue.main.asyncAfter(deadline: .now() + processingTimeoutSeconds, execute: item)
    }

    private func cancelProcessingTimeout() {
        processingTimeout?.cancel()
        processingTimeout = nil
    }

    /// Used by the toggle hotkey and psyflow:// URLs.
    func toggle() {
        switch state {
        case .idle:      startRecording()
        case .recording: stopAndProcess()
        case .processing: break
        }
    }

    // MARK: Helpers

    /// Parakeet rejects audio under 300 ms at 16 kHz. Treating that as an empty dictation turns an
    /// accidental hotkey tap into a quiet "nothing heard" instead of an error.
    static func hasUsableAudio(sampleCount: Int) -> Bool {
        sampleCount >= Int(0.3 * 16_000)
    }

    /// Merges the global dictionary into a profile, globals first. Vocabulary is de-duplicated
    /// case-insensitively. The profile's key, prompt and flags are unchanged.
    private func effectiveMode(_ mode: Mode) -> Mode {
        Self.effectiveMode(mode, globals: globalSettings)
    }

    /// Static so the headless `--probe` pipeline uses the same merge as the app.
    static func effectiveMode(_ mode: Mode, globals: GlobalSettings) -> Mode {
        var m = mode
        // Requires both the global switch and the mode's own flag.
        m.smartCleanup = mode.smartCleanup && globals.smartCleanup
        let gv = globals.vocabulary, gr = globals.replacements
        if !gv.isEmpty { m.vocabulary = GlobalSettings.normalizeTerms(gv + mode.vocabulary) }
        if !gr.isEmpty { m.replacements = gr + mode.replacements }
        return m
    }

    // MARK: Writing-style learning

    private var styleLearnInFlight = false   // main thread; keeps rebuilds from racing their commits

    /// Relearns the per-context style cards from history once total words cross the next milestone
    /// (or when `force` is set). Analysis runs off-main; the commit happens on main.
    func maybeLearnStyle(force: Bool = false) {
        guard !styleLearnInFlight else { return }
        let total = stats.totalWords
        guard force || styleCards.isRebuildDue(totalWords: total) else { return }
        styleLearnInFlight = true
        let recs = stats.records   // value copy, safe to hand off
        Task.detached(priority: .utility) { [weak self] in
            let cards = StyleLearner.learn(from: recs)
            DispatchQueue.main.async {
                guard let self else { return }
                self.styleLearnInFlight = false
                self.styleCards.commit(cards: cards, totalWords: total)
                Log.info("✨ writing style learned: \(cards.count) context(s) from \(total) words")
                self.onStyleLearned?(total)
            }
        }
    }

    var styleSummaryText: String { styleCards.summaryText }
    var styleProgressText: String { styleCards.progressText(totalWords: stats.totalWords) }

    private func logStats(_ text: String, audio: Double, processing: Double, audioPath: String?,
                          isSnippet: Bool = false) {
        let words = text.split { $0 == " " || $0 == "\n" }.count
        UsageCounters.shared.mode(activeMode.key)
        stats.record(DictationRecord(timestamp: Date(),
                                     appBundleID: activeContext.appBundleID,
                                     appName: activeContext.appName,
                                     modeKey: activeMode.key,
                                     words: words,
                                     characters: text.count,
                                     audioSeconds: audio,
                                     processingSeconds: processing,
                                     text: GlobalSettings.keepHistoryText() ? text : nil,
                                     audioPath: audioPath,
                                     snippet: isSnippet ? true : nil))
        onDictationLogged?()   // StatsStore isn't observable, so the UI refreshes on this
    }

    /// Saves the samples as a WAV under recordings/ and returns the path relative to the support dir.
    private func saveRecording(_ samples: [Float]) -> String? {
        let dir = ModeStore.supportDir.appendingPathComponent("recordings", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let name = Self.tsFormatter.string(from: Date()) + ".wav"
        do {
            try AudioRecorder.writeWAV(samples, to: dir.appendingPathComponent(name))
            return "recordings/\(name)"
        } catch {
            Log.warn("save recording failed: \(error.localizedDescription)")
            return nil
        }
    }

    private static let tsFormatter: DateFormatter = {
        let f = DateFormatter(); f.dateFormat = "yyyyMMdd-HHmmss-SSS"; return f
    }()

    /// Runs a mode's script with the text on stdin and in $PSYFLOW_TEXT; non-empty stdout replaces
    /// the text. Uses a GCD queue so the blocking wait doesn't tie up the Swift concurrency pool.
    private func runModeScript(_ script: String, text: String) async -> String? {
        await withCheckedContinuation { (cont: CheckedContinuation<String?, Never>) in
            DispatchQueue.global(qos: .userInitiated).async {
                let p = Process()
                p.executableURL = URL(fileURLWithPath: "/bin/bash")
                p.arguments = ["-c", script]
                var env = ProcessInfo.processInfo.environment
                env["PSYFLOW_TEXT"] = text
                p.environment = env
                let inPipe = Pipe(), outPipe = Pipe()
                p.standardInput = inPipe; p.standardOutput = outPipe; p.standardError = FileHandle.nullDevice
                do {
                    try p.run()
                    inPipe.fileHandleForWriting.write(text.data(using: .utf8) ?? Data())
                    try? inPipe.fileHandleForWriting.close()
                    let out = outPipe.fileHandleForReading.readDataToEndOfFile()
                    p.waitUntilExit()
                    let s = String(data: out, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
                    cont.resume(returning: (s?.isEmpty == false) ? s : nil)
                } catch {
                    Log.warn("mode script failed: \(error.localizedDescription)")
                    cont.resume(returning: nil)
                }
            }
        }
    }

    private func setState(_ s: State) {
        state = s
        DispatchQueue.main.async { self.onStateChange?(s) }
    }
}
