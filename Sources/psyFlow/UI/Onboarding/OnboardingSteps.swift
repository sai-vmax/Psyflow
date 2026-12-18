import AppKit
import SwiftUI

// MARK: - 1. Welcome

struct WelcomeStep: View {
    @ObservedObject var model: OnboardingModel

    var body: some View {
        VStack(spacing: 0) {
            Spacer()
            Image(nsImage: BrandMark.badge(size: 112))
                .shadow(color: .black.opacity(0.18), radius: 12, y: 6)
                .padding(.bottom, 22)
            Text("Psyflow")
                .font(.system(size: 40, weight: .bold, design: .rounded))
            Text("Dictation should be free.")
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(.secondary)
                .padding(.top, 4)
            Text("Speak in any app. Everything runs on your Mac.")
                .font(.body)
                .foregroundStyle(.secondary)
                .padding(.top, 14)
            Spacer()
            Button { model.next() } label: {
                Text("Get Started").frame(minWidth: 160)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .keyboardShortcut(.defaultAction)
            .padding(.bottom, 44)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.horizontal, 40)
    }
}

// MARK: - 2. Permissions

struct PermissionsStep: View {
    @ObservedObject var model: OnboardingModel

    var body: some View {
        StepScroll {
            StepHeader(symbol: "lock.shield",
                       title: model.repair ? "Psyflow needs access again" : "Allow access",
                       subtitle: "Psyflow needs two permissions to hear you and type for you. Nothing leaves your Mac.")

            SetupCard(spacing: 0) {
                PermissionRow(symbol: "mic.fill", title: "Microphone",
                              why: "To hear you while you hold the shortcut.",
                              granted: model.micGranted,
                              button: model.micStatus == .notDetermined ? "Allow" : "Open Settings",
                              action: model.requestMic)
                Divider().padding(.vertical, 12)
                PermissionRow(symbol: "accessibility", title: "Accessibility",
                              why: "To catch the shortcut in any app and type the text where you are.",
                              granted: model.axGranted,
                              button: "Open Settings",
                              action: model.requestAccessibility)
                if model.axNeedsRelaunch && !model.axGranted {
                    relaunchNote.padding(.top, 12)
                }
            }

            if SystemAudioPermission.isSupported && !model.repair {
                SetupCard {
                    PermissionRow(symbol: "speaker.wave.2.fill", title: "System Audio Recording",
                                  why: "To pause music while you dictate. Psyflow only checks whether something is playing.",
                                  granted: model.systemAudio == .granted,
                                  optional: true,
                                  button: model.systemAudio == .denied ? "Open Settings" : "Allow",
                                  action: model.requestSystemAudio)
                }
            }
        }
    }

    private var relaunchNote: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "info.circle.fill").foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 6) {
                Text("Already turned on Psyflow in Settings?")
                    .font(.callout.weight(.semibold))
                Text("macOS sometimes only notices after Psyflow restarts. If it's on and still shows as off here, "
                     + "remove Psyflow from the list with the minus button, then add it again.")
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if model.canRelaunch {
                    Button("Restart Psyflow") { model.relaunch() }
                        .controlSize(.small)
                } else {
                    Text("Quit and open Psyflow again. Setup picks up here.")
                        .font(.callout).foregroundStyle(.secondary)
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.orange.opacity(0.10)))
    }
}

private struct PermissionRow: View {
    let symbol: String
    let title: String
    let why: String
    let granted: Bool
    var optional = false
    let button: String
    let action: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            RowIcon(symbol: symbol, tint: optional ? .secondary : .accentColor)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(title).font(.headline)
                    if optional { OptionalBadge() }
                }
                Text(why)
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            if granted {
                ReadyLabel(text: "Allowed")
            } else {
                Button(button, action: action)
            }
        }
        .animation(.smooth(duration: 0.25), value: granted)
    }
}

// MARK: - 3. Models

struct ModelsStep: View {
    @ObservedObject var model: OnboardingModel
    @ObservedObject private var models: ModelManager = .shared
    @State private var tier: ModelTier.Kind = ModelManager.shared.recommendedTier.kind

    var body: some View {
        StepScroll {
            StepHeader(symbol: "cpu",
                       title: "Models",
                       subtitle: "Both run on your Mac. After this, Psyflow works offline.")
            speechCard
            cleanupCard
        }
        .onAppear { if let job = models.job { tier = job.kind } }
    }

    // MARK: Speech

    private var speechCard: some View {
        SetupCard {
            HStack(alignment: .center, spacing: 12) {
                RowIcon(symbol: "waveform")
                VStack(alignment: .leading, spacing: 2) {
                    Text("Speech model").font(.headline)
                    Text(speechDetail)
                        .font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 12)
                switch model.speech {
                case .ready: ReadyLabel()
                case .failed: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                case .downloading, .loading: ProgressView().controlSize(.small)
                }
            }
            if model.speech == .downloading {
                ProgressView().progressViewStyle(.linear)
            }
        }
    }

    private var speechDetail: String {
        switch model.speech {
        case .ready: return "Turns your voice into text."
        case .loading: return "Loading…"
        case .downloading: return "Downloading, about \(byteString(SpeechModelFiles.approxBytes)). This starts by itself."
        case .failed: return "Couldn't get it this time. Psyflow tries again the next time you dictate."
        }
    }

    // MARK: Cleanup

    private var cleanupCard: some View {
        SetupCard {
            HStack(alignment: .center, spacing: 12) {
                RowIcon(symbol: "sparkles")
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text("AI cleanup").font(.headline)
                        OptionalBadge()
                    }
                    Text("Fixes self-corrections, formats email and powers command mode.")
                        .font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 12)
                if models.isReady { ReadyLabel() }
            }

            if models.isReady {
                Text("Using \(activeName).").font(.callout).foregroundStyle(.secondary)
            } else if let job = models.job {
                progress(job)
            } else {
                picker
            }

            if let error = models.lastError, !models.isReady {
                Text(error).font(.caption).foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var activeName: String {
        if let t = ModelTier.all.first(where: { models.isActive($0.kind) }) { return "\(t.name) (\(t.model))" }
        return models.activeModel?.lastPathComponent ?? "a local model"
    }

    private var picker: some View {
        let chosen = ModelTier.tier(tier)
        let partial: Double = {
            if case .notDownloaded(let p) = models.status(of: tier) { return p }
            return 0
        }()
        return VStack(alignment: .leading, spacing: 12) {
            Divider()
            Text("We picked \(models.recommendedTier.name) for your \(models.ramGB) GB Mac.")
                .font(.callout)
            if models.offeredTiers.count > 1 {
                Picker("Model", selection: $tier) {
                    ForEach(models.offeredTiers) { Text($0.name).tag($0.kind) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }
            VStack(alignment: .leading, spacing: 2) {
                Text("\(chosen.model). \(chosen.summary)").font(.callout)
                Text("\(byteString(models.downloadSize(for: tier))) download · uses about \(chosen.memoryGB) GB of memory")
                    .font(.caption).foregroundStyle(.secondary)
            }
            HStack(spacing: 14) {
                Button(partial > 0 ? "Resume Download" : "Download") { models.download(tier) }
                Button("Skip — dictation works without it") {
                    model.skippedCleanup = true
                    model.next()
                }
                .buttonStyle(.link)
                .disabled(!model.canContinue)
                Spacer()
            }
            if model.skippedCleanup {
                Text("Skipped. You can add it any time in Settings.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func progress(_ job: ModelManager.Job) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Divider()
            Text("Downloading \(ModelTier.tier(job.kind).name) (\(ModelTier.tier(job.kind).model))")
                .font(.callout)
            HStack(spacing: 10) {
                ProgressView(value: job.fraction)
                Text(job.verifying ? "Checking…" : "\(Int(job.fraction * 100))%")
                    .font(.caption).monospacedDigit().foregroundStyle(.secondary)
                    .frame(width: 56, alignment: .trailing)
                Button("Cancel") { models.cancel() }
            }
            Text("You can continue while it downloads.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

// MARK: - 4. Import

struct ImportStep: View {
    @ObservedObject var model: OnboardingModel
    @State private var fileError: String?
    @State private var checkedDocuments = false

    var body: some View {
        StepScroll {
            StepHeader(symbol: "square.and.arrow.down",
                       title: "Coming from another dictation app?",
                       subtitle: "Bring your vocabulary, replacements and snippets. Nothing you already have changes.")

            if let previews = model.importPreviews {
                if previews.isEmpty {
                    SetupCard {
                        Text("No other dictation apps found on this Mac.")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                } else {
                    SetupCard(spacing: 0) {
                        ForEach(Array(previews.enumerated()), id: \.element.id) { i, p in
                            if i > 0 { Divider().padding(.vertical, 12) }
                            row(p)
                        }
                    }
                }
            } else {
                SetupCard {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("Looking for other apps…").font(.callout).foregroundStyle(.secondary)
                    }
                }
            }

            HStack {
                Button("Choose File…") { chooseFile() }
                    .help("A settings file, dictionary export or backup from another dictation app")
                if !checkedDocuments {
                    Button("Check Documents for Superwhisper") { Task { await scan(includeDocuments: true) } }
                        .help("Superwhisper keeps its settings in your Documents folder; macOS may ask once for access.")
                }
                if let fileError {
                    Text(fileError).font(.caption).foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
            }
        }
        .task { await scan() }
    }

    private func row(_ p: DictationImporter.ImportPreview) -> some View {
        HStack(alignment: .center, spacing: 12) {
            RowIcon(symbol: "app.badge", tint: .secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(p.source).font(.headline)
                Text(model.importStatus[p.id] ?? p.summary.capitalizedFirst)
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .help(p.origin.path)
            Spacer(minLength: 12)
            if model.importStatus[p.id] != nil {
                ReadyLabel(text: "Imported")
            } else {
                Button("Import") { runImport(p) }
                    .disabled(p.isEmpty)
            }
        }
    }

    private func scan(includeDocuments: Bool = false) async {
        if includeDocuments { checkedDocuments = true } else if model.importPreviews != nil { return }
        // Reading another app's database can take a moment; keep it off the main thread.
        let found = await Task.detached(priority: .userInitiated) {
            DictationImporter.detect(includeDocuments: includeDocuments)
        }.value
        model.importPreviews = found
    }

    private func chooseFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json, .commaSeparatedText]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let p = try DictationImporter.preview(fileAt: url)
            var list = model.importPreviews ?? []
            list.removeAll { $0.id == p.id }
            list.append(p)
            model.importPreviews = list
            model.importStatus[p.id] = nil
            fileError = p.isEmpty ? "Nothing to import in \(url.lastPathComponent)." : nil
        } catch {
            fileError = error.localizedDescription
        }
    }

    private func runImport(_ p: DictationImporter.ImportPreview) {
        let r = DictationImporter.apply(p, to: model.hooks.settings)
        if r.added == 0 {
            model.importStatus[p.id] = "Nothing new. You already have all of it."
        } else {
            var tally = ImportTally()
            tally.add(r)
            model.imported.add(r)
            model.importStatus[p.id] = "Added \(tally.summary)."
            model.hooks.onImported()
        }
    }
}

// MARK: - 5. Usage stats

struct UsageStep: View {
    var body: some View {
        StepScroll {
            StepHeader(symbol: "chart.bar.xaxis",
                       title: "Help improve Psyflow",
                       subtitle: "Optional, and off unless you turn it on. You can change it any time in Settings.")
            SetupCard { UsageStatsToggle() }
        }
    }
}

// MARK: - 6. Leaderboard

struct LeaderboardStep: View {
    @ObservedObject var model: OnboardingModel
    @ObservedObject private var client: LeaderboardClient = .shared

    var body: some View {
        if client.isAvailable && !client.isJoined {
            StepScroll {
                SetupCard {
                    LeaderboardJoinForm(client: client,
                                        onJoined: { _ in model.next() },
                                        onSkip: { model.next() },
                                        skipTitle: "Not now")
                }
            }
        } else {
            StepScroll {
                StepHeader(symbol: "trophy", title: "Leaderboard")
                SetupCard {
                    if client.isJoined, let name = client.profile.displayName {
                        HStack(spacing: 8) {
                            Text("You're on the leaderboard as").foregroundStyle(.secondary)
                            Text(name).fontWeight(.semibold)
                            if client.profile.chipBadge != nil { ChipBadge(chip: client.chip) }
                        }
                        .font(.callout)
                    } else {
                        Text("The leaderboard opens soon — you can join later from the Leaderboard page.")
                            .font(.callout).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }
}

// MARK: - 7. Done

struct DoneStep: View {
    @ObservedObject var model: OnboardingModel
    @ObservedObject private var models: ModelManager = .shared
    @ObservedObject private var usage: UsageClient = .shared
    @ObservedObject private var leaderboard: LeaderboardClient = .shared
    @State private var practice = ""
    @FocusState private var practiceFocused: Bool

    var body: some View {
        StepScroll {
            StepHeader(symbol: "checkmark.seal.fill",
                       title: "You're set",
                       subtitle: "Change any of this later in Settings.")

            SetupCard(spacing: 0) {
                shortcutRow
                Divider().padding(.vertical, 10)
                SummaryRow(symbol: "sparkles", title: "AI cleanup") { Text(cleanupValue).foregroundStyle(.secondary) }
                if !model.imported.isEmpty {
                    Divider().padding(.vertical, 10)
                    SummaryRow(symbol: "square.and.arrow.down", title: "Imported") { Text(model.imported.summary).foregroundStyle(.secondary) }
                }
                Divider().padding(.vertical, 10)
                SummaryRow(symbol: "chart.bar.xaxis", title: "Usage stats") { Text(usage.isEnabled ? "On" : "Off").foregroundStyle(.secondary) }
                Divider().padding(.vertical, 10)
                SummaryRow(symbol: "trophy", title: "Leaderboard") { leaderboardValue }
            }

            SetupCard(spacing: 8) {
                TextField("Try it: click here, hold \(model.hotkeyName) and say hello.",
                          text: $practice, axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(.body)
                    .lineLimit(3...5)
                    .focused($practiceFocused)
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color(nsColor: .textBackgroundColor)))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(practiceFocused ? Color.accentColor.opacity(0.6) : Color.primary.opacity(0.1)))
            }
        }
        .onChange(of: practiceFocused) { _, focused in model.practiceFocused = focused }
    }

    private var shortcutRow: some View {
        SummaryRow(symbol: "keyboard", title: "Hold \(model.hotkeyName) to talk",
                   detail: model.learningKey ? "Press the key you want to use…" : "Or tap it to start, and tap again to stop.") {
            Button("Change…") { model.learnKey() }
                .disabled(model.learningKey)
        }
    }

    private var cleanupValue: String {
        if models.isReady {
            return ModelTier.all.first(where: { models.isActive($0.kind) })?.name
                ?? models.activeModel?.lastPathComponent ?? "On"
        }
        if let job = models.job { return "Downloading, \(Int(job.fraction * 100))%" }
        return "Off"
    }

    @ViewBuilder
    private var leaderboardValue: some View {
        let p = leaderboard.profile
        if p.joined, let name = p.displayName {
            HStack(spacing: 6) {
                Text(name).foregroundStyle(.secondary)
                if p.chipBadge != nil { ChipBadge(chip: leaderboard.chip) }
            }
        } else {
            Text("Not joined").foregroundStyle(.secondary)
        }
    }
}

private struct SummaryRow<Value: View>: View {
    let symbol: String
    let title: String
    var detail: String? = nil
    @ViewBuilder var value: Value

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            RowIcon(symbol: symbol)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                if let detail {
                    Text(detail).font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 12)
            value.font(.callout)
        }
    }
}

private extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}
