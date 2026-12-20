import Foundation
import FluidAudio

/// Cohere Transcribe 2.0 Nano through FluidAudio (CoreML on the Neural Engine), with automatic
/// language detection. The model is downloaded on first use from a pinned commit of its Hugging Face
/// repo, every file checked by SHA-256 (`PinnedSpeechModels`); after that everything runs offline.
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
            let model = CohereAsrConfig.Model.transcribe2Nano
            let repo = model.repo

            // The shared FluidAudio cache at <base>/<folderName>. The full set has the re-exported encoder
            // (v3) and decoder (v4) that decode correctly on every Neural Engine (FluidAudio #1242); the
            // "base" set still names the earlier pair, which some chips turn into garbage. The pipeline
            // loads the newest files present.
            PinnedSpeechModels.keepFluidAudioOffline()
            let base = MLModelConfigurationUtils.defaultModelsDirectory()
            let modelDir = base.appendingPathComponent(repo.folderName)
            let missing = PinnedSpeechModels.missing(PinnedSpeechModels.cohere, in: modelDir)
            if !missing.isEmpty {
                // Only touch the network when something is missing, so the model loads offline.
                onStatus?("Downloading speech model…")
                Log.info("Cohere: fetching \(missing.count) pinned file(s): \(missing.map(\.path).joined(separator: ", "))")
                do {
                    try await PinnedSpeechModels.install(PinnedSpeechModels.cohere, into: modelDir)
                } catch where Self.canLoadFilesOnDisk(in: modelDir) {
                    Log.warn("Cohere: update failed (\(error.localizedDescription)); using the model files already on disk")
                }
            }

            let loadFromDisk = {
                try await CoherePipeline.loadModels(encoderDir: modelDir, decoderDir: modelDir, vocabDir: modelDir,
                                                    model: model, wordTimestamps: false)
            }
            let models: CoherePipeline.LoadedModels
            do {
                models = try await loadFromDisk()
            } catch {
                // A damaged file of the right size: check every file against its pin, fix, retry once.
                guard try await PinnedSpeechModels.repair(PinnedSpeechModels.cohere, in: modelDir) else { throw error }
                models = try await loadFromDisk()
            }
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

    /// The names in `files` that aren't in `dir`.
    static func missingFiles(_ files: Set<String>, in dir: URL) -> Set<String> {
        files.filter { !FileManager.default.fileExists(atPath: dir.appendingPathComponent($0).path) }
    }

    /// Whether `dir` holds a set the pipeline can load: any encoder, either static decoder and the
    /// vocabulary. Installs from before the full set have the earlier encoder and the v3 decoder.
    static func canLoadFilesOnDisk(in dir: URL) -> Bool {
        typealias N = ModelNames.CohereTranscribe
        let has = { (name: String) in FileManager.default.fileExists(atPath: dir.appendingPathComponent(name).path) }
        return [N.encoderV3CompiledFile, N.encoderV2CompiledFile, N.encoderCompiledFile].contains(where: has)
            && [N.decoderCacheExternalV4CompiledFile, N.decoderCacheExternalV3CompiledFile].contains(where: has)
            && has(N.vocab)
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
        // transcribeLong, not transcribe: one window holds 35 s, and transcribe silently drops anything
        // past that. Up to 35 s the two are identical; longer audio runs in overlapping 35 s windows
        // stitched where they agree.
        let result = try await pipe.transcribeLong(audio: samples, models: models, language: language,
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