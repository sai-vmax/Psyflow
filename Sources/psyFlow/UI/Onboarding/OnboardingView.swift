import SwiftUI

/// The setup window's content: step dots, the current step, and Back / Continue.
struct OnboardingView: View {
    @ObservedObject var model: OnboardingModel
    @ObservedObject private var leaderboard: LeaderboardClient = .shared

    static let size = CGSize(width: 640, height: 600)

    var body: some View {
        VStack(spacing: 0) {
            if model.step != .welcome && model.steps.count > 1 {
                StepDots(count: model.steps.count - 1, current: model.stepNumber - 1)
                    .padding(.top, 16)
                    .padding(.bottom, 4)
                    .transition(.opacity)
            }

            ZStack {
                stepView
                    .id(model.step)
                    .transition(slide)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()

            if model.step != .welcome {
                footer.transition(.opacity)
            }
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var slide: AnyTransition {
        let dx: CGFloat = 36
        return .asymmetric(
            insertion: .offset(x: model.forward ? dx : -dx).combined(with: .opacity),
            removal: .offset(x: model.forward ? -dx : dx).combined(with: .opacity))
    }

    @ViewBuilder
    private var stepView: some View {
        switch model.step {
        case .welcome:     WelcomeStep(model: model)
        case .permissions: PermissionsStep(model: model)
        case .models:      ModelsStep(model: model)
        case .importData:  ImportStep(model: model)
        case .usage:       UsageStep()
        case .leaderboard: LeaderboardStep(model: model)
        case .done:        DoneStep(model: model)
        }
    }

    // MARK: Footer

    /// The join form brings its own Join and Not now buttons.
    private var formOwnsButtons: Bool {
        model.step == .leaderboard && leaderboard.isAvailable && !leaderboard.isJoined
    }

    private var continueTitle: String {
        if model.repair { return "Done" }
        switch model.step {
        case .importData: return model.imported.isEmpty ? "Skip" : "Continue"
        case .done: return "Start dictating"
        default: return "Continue"
        }
    }

    private var footer: some View {
        VStack(spacing: 0) {
            Divider()
            HStack(spacing: 12) {
                if model.canGoBack {
                    Button("Back") { model.back() }
                        .controlSize(.large)
                }
                Spacer()
                if model.step == .permissions && !model.canContinue {
                    Text("Allow both to continue.")
                        .font(.callout).foregroundStyle(.secondary)
                }
                if !formOwnsButtons {
                    Button(continueTitle) { model.next() }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                        .keyboardShortcut(model.practiceFocused ? nil : .defaultAction)
                        .disabled(!model.canContinue)
                }
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 14)
        }
    }
}

/// A slim row of capsules, the current one wider and tinted.
private struct StepDots: View {
    let count: Int
    let current: Int

    var body: some View {
        HStack(spacing: 6) {
            ForEach(0..<count, id: \.self) { i in
                Capsule()
                    .fill(i <= current ? Color.accentColor : Color.primary.opacity(0.12))
                    .frame(width: i == current ? 22 : 8, height: 4)
            }
        }
        .animation(.smooth(duration: 0.3), value: current)
        .accessibilityElement()
        .accessibilityLabel("Step \(current + 1) of \(count)")
    }
}

// MARK: - Shared pieces

/// Centered symbol, title and one line under it, at the top of each step.
struct StepHeader: View {
    let symbol: String
    let title: String
    var subtitle: String? = nil

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: 30, weight: .medium))
                .foregroundStyle(Color.accentColor)
                .frame(height: 36)
            Text(title)
                .font(.system(size: 24, weight: .bold))
                .multilineTextAlignment(.center)
            if let subtitle {
                Text(subtitle)
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: 480)
        .padding(.bottom, 6)
    }
}

/// Scrolls when a step runs long, with the same margins on every step.
struct StepScroll<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        ScrollView {
            VStack(spacing: 18) { content }
                .frame(maxWidth: 520)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 28)
                .padding(.top, 20)
                .padding(.bottom, 24)
        }
        .scrollBounceBehavior(.basedOnSize)
    }
}

/// The rounded card the Activity page uses.
struct SetupCard<Content: View>: View {
    var spacing: CGFloat = 12
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: spacing) { content }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor)))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.06)))
    }
}

/// A tinted SF Symbol in a rounded square, for card rows.
struct RowIcon: View {
    let symbol: String
    var tint: Color = .accentColor

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(tint)
            .frame(width: 32, height: 32)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(tint.opacity(0.12)))
    }
}

/// Green check and a word, for anything that's done.
struct ReadyLabel: View {
    var text = "Ready"

    var body: some View {
        Label(text, systemImage: "checkmark.circle.fill")
            .labelStyle(.titleAndIcon)
            .font(.callout.weight(.medium))
            .foregroundStyle(.green)
            .fixedSize()
    }
}

struct OptionalBadge: View {
    var body: some View {
        Text("Optional")
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 6).padding(.vertical, 1)
            .background(Capsule().fill(Color.primary.opacity(0.07)))
            .fixedSize()
    }
}

func byteString(_ bytes: Int64) -> String {
    ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
}
