import Foundation
import FluidAudio

/// Cohere Transcribe 2.0 Nano through FluidAudio (CoreML on the Neural Engine), with automatic
/// language detection. The model is downloaded from Hugging Face on first use and cached; after
/// that everything runs offline.
///
/// Same shape as `ParakeetTranscriber`: lazy load, status callback, idle unload. `CoherePipeline`
/// has no `cleanup()`, so unloading just drops the references.
final class CohereTranscriber: Transcriber {
    // These are touched from the dictation task, the load task and the main thread (idle unload).
    // The lock is never held across an `await`: transcribe() snapshots, then awaits on the snapshot.
    private let stateLock = NSLock()
    private var pipeline: CoherePipeline?
    private var loadedModels: CoherePipeline.LoadedModels?
    private var loadTask: Task<Void, Never>?
    private var ready = false
    var isReady: Bool { stateLock.lock(); defer { stateLock.unlock() }; return ready }

    private func withState<T>(_ body: () -> T) -> T { stateLock.lock(); defer { stateLock.unlock() }; return body() }

    /// Status text for the menu bar.
    var onStatus: ((String) -> Void)?

    /// Idle time after the last transcription before the model is unloaded. It reloads on next use.
    var idleUnloadAfter: TimeInterval = 30 * 60
    private var idleUnloadItem: DispatchWorkItem?

    /// Starts the model download and load in the background.
    func preload() {
        let shouldStart = withState { () -> Bool in
            guard pipeline == nil, loadTask == nil else { return false }
            loadTask = Task { await load() }
            return true
        }
        _ = shouldStart
    }

    private func load() async {
        if withState({ pipeline != nil }) { return }
        do {
            onStatus?("Downloading speech model (first run)…")
            let model = CohereAsrConfig.Model.transcribe2Nano
            let repo = model.repo

            // Downloads into the shared FluidAudio cache at <base>/<folderName>. The "base" variant skips
            // the word-timestamp heads, which are never used.
            let base = MLModelConfigurationUtils.defaultModelsDirectory()
            try await ModelHub.download(repo, to: base, variant: "base")
            let modelDir = base.appendingPathComponent(repo.folderName)

            let models = try await CoherePipeline.loadModels(
                encoderDir: modelDir, decoderDir: modelDir, vocabDir: modelDir,
                model: model, wordTimestamps: false)
            let pipeline = CoherePipeline()
            withState {
                self.pipeline = pipeline
                self.loadedModels = models
                self.ready = true
            }
            onStatus?("Ready to dictate")
            Log.info("Cohere Transcribe 2.0 Nano loaded (CoreML/ANE)")
        } catch {
            Log.error("Cohere load failed: \(error.localizedDescription)")
            withState { loadTask = nil }   // let the next preload or dictation retry
            UsageCounters.shared.count(.modelDownloadError)
            onStatus?("Speech engine failed to load — see psyflow.log")
        }
    }

    /// `mode` must be the effective mode (`DictationController.effectiveMode`) so the global Smart
    /// Cleanup switch applies here too.
    func transcribe(samples: [Float], mode: Mode) async throws -> TranscriptionResult {
        try await transcribe(samples: samples,
                             transcriptMode: Self.usesCleanTranscript(for: mode) ? .clean : .verbatim)
    }

    /// With Smart Cleanup on, the model's `.clean` mode drops fillers, stutters and false starts. It
    /// works from the audio, so it catches repeats like "even even" that text rules miss. Otherwise
    /// `.verbatim`.
    static func usesCleanTranscript(for mode: Mode) -> Bool { mode.smartCleanup }

    /// Transcribes with an explicit transcript mode.
    func transcribe(samples: [Float], transcriptMode: CohereAsrConfig.TranscriptMode) async throws -> TranscriptionResult {
        var pipe = withState { pipeline }
        var models = withState { loadedModels }
        if pipe == nil || models == nil {
            await withState({ loadTask })?.value   // wait for an in-flight load
            pipe = withState { pipeline }
            models = withState { loadedModels }
            if pipe == nil || models == nil { await load(); pipe = withState { pipeline }; models = withState { loadedModels } }
        }
        guard let pipe, let models else {
            throw NSError(domain: "Psyflow", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "Cohere model not loaded"])
        }
        // nil lets the model detect the language from the audio.
        let language: CohereAsrConfig.Language? = nil
        let result = try await pipe.transcribe(audio: samples, models: models, language: language,
                                               transcriptMode: transcriptMode)
        scheduleIdleUnload()
        return TranscriptionResult(text: result.text, processingTime: result.totalSeconds)
    }

    /// Restarts the idle-unload timer.
    private func scheduleIdleUnload() {
        DispatchQueue.main.async {
            self.idleUnloadItem?.cancel()
            let item = DispatchWorkItem { [weak self] in self?.unload() }
            self.idleUnloadItem = item
            DispatchQueue.main.asyncAfter(deadline: .now() + self.idleUnloadAfter, execute: item)
        }
    }

    private func unload() {
        let had = withState { () -> Bool in
            let had = pipeline != nil
            pipeline = nil; loadedModels = nil; ready = false; loadTask = nil
            return had
        }
        guard had else { return }
        onStatus?("Ready to dictate")   // reloads on next use, so the UI doesn't need to know
        Log.info("Cohere unloaded after \(Int(idleUnloadAfter / 60)) min idle; freed model memory")
    }
}