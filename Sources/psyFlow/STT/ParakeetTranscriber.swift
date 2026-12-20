import Foundation
import FluidAudio

/// In-process Parakeet TDT v3 speech-to-text through FluidAudio (CoreML on the Neural Engine).
/// The model is downloaded on first use from a pinned commit of its Hugging Face repo, every file
/// checked by SHA-256 (`PinnedSpeechModels`); after that it runs offline.
final class ParakeetTranscriber: Transcriber {
    // `asr`, `ready` and `loadTask` are used from the dictation task, the load task and the main
    // thread (idle unload), so they sit behind a lock. The lock is never held across an `await`:
    // transcribe() snapshots the manager and awaits on the snapshot.
    private let stateLock = NSLock()
    private var asr: AsrManager?
    private var loadTask: Task<Void, Never>?
    private var ready = false
    var isReady: Bool { stateLock.lock(); defer { stateLock.unlock() }; return ready }

    private func withState<T>(_ body: () -> T) -> T { stateLock.lock(); defer { stateLock.unlock() }; return body() }

    /// Status text for the UI, e.g. "Downloading model…".
    var onStatus: ((String) -> Void)?

    /// Idle time after the last transcription before the model is unloaded to free about 600 MB.
    /// It reloads on the next dictation.
    var idleUnloadAfter: TimeInterval = 30 * 60
    private var idleUnloadItem: DispatchWorkItem?

    /// Starts the model download and load in the background. Call at launch.
    func preload() {
        let shouldStart = withState { () -> Bool in
            guard asr == nil, loadTask == nil else { return false }
            loadTask = Task { await load() }
            return true
        }
        _ = shouldStart
    }

    private func load() async {
        if withState({ asr != nil }) { return }
        do {
            PinnedSpeechModels.keepFluidAudioOffline()
            let dir = AsrModels.defaultCacheDirectory(for: .v3)
            let missing = PinnedSpeechModels.missing(PinnedSpeechModels.parakeet, in: dir)
            if !missing.isEmpty {
                onStatus?("Downloading speech model (first run)…")
                Log.info("Parakeet: fetching \(missing.count) pinned file(s): \(missing.map(\.path).joined(separator: ", "))")
                do {
                    try await PinnedSpeechModels.install(PinnedSpeechModels.parakeet, into: dir)
                } catch where AsrModels.modelsExist(at: dir, version: .v3) {
                    Log.warn("Parakeet: update failed (\(error.localizedDescription)); using the model files already on disk")
                }
            }
            let models: AsrModels
            do {
                models = try await AsrModels.load(from: dir, version: .v3)
            } catch {
                guard try await PinnedSpeechModels.repair(PinnedSpeechModels.parakeet, in: dir) else { throw error }
                models = try await AsrModels.load(from: dir, version: .v3)
            }
            let manager = AsrManager(config: .default)
            try await manager.loadModels(models)
            withState { asr = manager; ready = true }
            onStatus?("Ready to dictate")
            Log.info("Parakeet v3 loaded (CoreML/ANE)")
        } catch {
            Log.error("Parakeet load failed: \(error.localizedDescription)")
            onStatus?("Speech engine failed to load — see psyflow.log")
        }
    }

    func transcribe(samples: [Float], mode: Mode) async throws -> TranscriptionResult {
        var manager = withState { asr }
        if manager == nil {
            await withState({ loadTask })?.value   // wait for an in-flight load…
            manager = withState { asr }
            if manager == nil { await load(); manager = withState { asr } }   // …or load now
        }
        guard let manager else {
            throw NSError(domain: "Psyflow", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "Parakeet model not loaded"])
        }
        // Each utterance gets a fresh decoder state.
        var decoderState = try TdtDecoderState()
        let result = try await manager.transcribe(samples, decoderState: &decoderState)
        scheduleIdleUnload()
        return TranscriptionResult(text: result.text, processingTime: result.processingTime)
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
        let manager: AsrManager? = withState {
            let m = asr
            asr = nil; ready = false; loadTask = nil
            return m
        }
        guard let manager else { return }
        Task { await manager.cleanup() }   // releases CoreML resources
        onStatus?("Ready to dictate")   // the model reloads on next use
        Log.info("Parakeet unloaded after \(Int(idleUnloadAfter / 60)) min idle; freed model memory")
    }
}
