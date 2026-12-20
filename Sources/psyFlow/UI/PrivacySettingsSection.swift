import SwiftUI

/// Settings rows for the two opt-ins. Drop into a `Form` with `.formStyle(.grouped)`.
/// `onManageLeaderboard` should open the Leaderboard pane.
struct PrivacySettingsSection: View {
    @ObservedObject var leaderboard: LeaderboardClient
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

    var body: some View {
        Section {
            Toggle(isOn: $saveRecordings) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Save recordings")
                    Text("Keeps each dictation's audio so you can play it back from History.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Toggle(isOn: $logDictatedText) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Include dictated text in the log")
                    Text("Helps when something goes wrong. Turn it off if you share psyflow.log in a bug report.")
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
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
            UsageStatsToggle(usage: usage)

            LabeledContent {
                Button("Manage…", action: onManageLeaderboard)
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Leaderboard")
                    Text(status).font(.caption).foregroundStyle(.secondary)
                }
            }
        } header: {
            Text("Privacy")
        } footer: {
            Text("Both are off unless you turn them on, and they use separate random IDs that are never sent together.")
                .font(.caption).foregroundStyle(.secondary)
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
