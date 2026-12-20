import SwiftUI

/// Settings rows for the two opt-ins. Drop into a `Form` with `.formStyle(.grouped)`.
/// `onManageLeaderboard` should open the Leaderboard pane.
struct PrivacySettingsSection: View {
    @ObservedObject var leaderboard: LeaderboardClient
    @ObservedObject private var models = ModelManager.shared
    private let usage: UsageClient
    var onManageLeaderboard: () -> Void

    /// Pass nil (the default) for the shared clients.
    @MainActor init(usage: UsageClient? = nil, leaderboard: LeaderboardClient? = nil,
                    onManageLeaderboard: @escaping () -> Void) {
        self.usage = usage ?? .shared
        self.leaderboard = leaderboard ?? .shared
        self.onManageLeaderboard = onManageLeaderboard
    }

    @AppStorage(GlobalSettings.saveRecordingsKey) private var saveRecordings = true
    @AppStorage(GlobalSettings.logDictatedTextKey) private var logDictatedText = true
    @AppStorage(GlobalSettings.keepHistoryTextKey) private var keepHistoryText = true
    @AppStorage(GlobalSettings.useClipboardKey) private var useClipboard = true
    @AppStorage(SecureMode.key) private var secure = false

    /// A storage switch: its own value normally, shown off and locked while Secure mode is on.
    private func stored(_ value: Binding<Bool>) -> Binding<Bool> {
        secure ? .constant(false) : value
    }

    var body: some View {
        Section {
            Toggle(isOn: Binding(get: { secure }, set: { SecureMode.set($0) })) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Secure mode")
                    Text(SecureMode.isManaged()
                         ? "Set by your organization."
                         : "Keeps no copy of what you say, never uses the clipboard, never contacts the Psyflow server, doesn't check for updates on its own, and only loads models made in the US or allied countries.")
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .disabled(SecureMode.isManaged())
            if secure && LlamaCppCleanup.allowedDefaultModel() == nil {
                // The size picked (or recommended) for this Mac, from Secure mode's IBM Granite list.
                let tier = models.tier(models.selected ?? models.recommendedTier.kind)
                VStack(alignment: .leading, spacing: 6) {
                    Text("AI cleanup is off until a model made in the US or an allied country is installed. Instant cleanup still runs.")
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if let job = models.job {
                        HStack {
                            ProgressView(value: job.fraction).frame(width: 140)
                            Text(job.verifying ? "Verifying…" : "\(Int(job.fraction * 100))%")
                                .font(.caption).monospacedDigit().foregroundStyle(.secondary)
                            Button("Cancel") { models.cancel() }
                        }
                    } else {
                        Button("Download \(tier.model) (\(ByteCountFormatter.string(fromByteCount: models.downloadSize(for: tier.kind), countStyle: .file)))") {
                            models.download(tier.kind)
                        }
                    }
                    if let error = models.lastError {
                        Text(error).font(.caption).foregroundStyle(.red)
                    }
                }
            }
        } header: {
            Text("Security")
        }

        Section {
            Toggle(isOn: stored($saveRecordings)) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Save recordings")
                    Text("Keeps each dictation's audio so you can play it back from History.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .disabled(secure)
            Toggle(isOn: stored($logDictatedText)) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Include dictated text in the log")
                    Text("Helps when something goes wrong. Turn it off if you share psyflow.log in a bug report.")
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .disabled(secure)
            Toggle(isOn: stored($keepHistoryText)) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Keep dictation text in History")
                    Text("Off keeps only counts and timings, so paste-last and style learning have nothing to work from.")
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .disabled(secure)
            Toggle(isOn: stored($useClipboard)) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Use the clipboard when text can't be typed")
                    Text("For when no text field is focused, remote-desktop windows, and undo. Off means Psyflow never touches the clipboard.")
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .disabled(secure)
            Button("Show in Finder") { NSWorkspace.shared.open(ModeStore.supportDir) }
                .buttonStyle(.link)
                .font(.caption)
        } header: {
            Text("Stored on this Mac")
        } footer: {
            Text("History, recordings and the log never leave your Mac. Turning a switch off stops saving from now on; what's already there stays until you delete it.")
                .font(.caption).foregroundStyle(.secondary)
        }

        Section {
            if secure {
                Text("Off. Secure mode never contacts the Psyflow server.")
                    .foregroundStyle(.secondary)
            } else {
                UsageStatsToggle(usage: usage)

                LabeledContent {
                    Button("Manage…", action: onManageLeaderboard)
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Leaderboard")
                        Text(status).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        } header: {
            Text("Privacy")
        } footer: {
            if !secure {
                Text("Both are off unless you turn them on, and they use separate random IDs that are never sent together.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var status: String {
        let p = leaderboard.profile
        guard p.joined, let name = p.displayName else { return "Not on the leaderboard" }
        return "On the leaderboard as \(name)" + (p.chipBadge.map { " (\($0))" } ?? "")
    }
}

/// The usage-stats switch with its one sentence and a "See what's shared" sheet.
/// Standalone, so Settings and onboarding can both use it.
struct UsageStatsToggle: View {
    @ObservedObject var usage: UsageClient
    @State private var showJSON = false

    /// Pass nil (the default) for the shared client.
    @MainActor init(usage: UsageClient? = nil) {
        self.usage = usage ?? .shared
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle(isOn: Binding(get: { usage.isEnabled },
                                 set: { on in Task { await usage.setEnabled(on) } })) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Share anonymous usage stats")
                    Text(usage.isAvailable ? UsageClient.summary : "Opens soon.")
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if let error = usage.lastError {
                        Text(error).font(.caption).foregroundStyle(.orange)
                    }
                }
            }
            .disabled(!usage.isAvailable || usage.busy)

            Button("See what's shared…") { showJSON = true }
                .buttonStyle(.link)
                .font(.caption)
        }
        .sheet(isPresented: $showJSON) {
            SharedJSONSheet(title: "What usage stats send",
                            detail: "The next report as it would go out. At most once an hour while on, only when something changed, seen only by the developer. Turning it off deletes what was sent.",
                            json: usage.previewJSON())
        }
    }
}
