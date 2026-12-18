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

    var body: some View {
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
