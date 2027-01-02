import SwiftUI
import AppKit

/// The Leaderboard pane: totals across Psyflow, then an intro until the person joins, then the board.
struct LeaderboardView: View {
    @ObservedObject var client: LeaderboardClient
    @ObservedObject var platform: PlatformStatsClient
    @State private var range: LeaderboardRange = .week
    @State private var sort: LeaderboardSort = .words
    @State private var chipFilter: ChipFilter?
    @State private var showJoin = false
    @State private var showShared = false
    @State private var showLinkCode = false
    @State private var confirmLeave = false

    /// Pass nil (the default) for the shared clients.
    @MainActor init(client: LeaderboardClient? = nil, platform: PlatformStatsClient? = nil) {
        self.client = client ?? .shared
        self.platform = platform ?? .shared
    }

    var body: some View {
        Group {
            if client.isJoined {
                board
            } else {
                intro
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .navigationTitle("Leaderboard")
        .task { await platform.load() }
        .sheet(isPresented: $showJoin) { LeaderboardJoinSheet(client: client) }
        .sheet(isPresented: $showLinkCode) { LinkCodeSheet(client: client) }
        .sheet(isPresented: $showShared) {
            SharedJSONSheet(title: "What the leaderboard gets",
                            detail: "Sent a couple of minutes after you dictate, only when something changed.",
                            json: client.previewJSON())
        }
        .alert(client.macs > 1 ? "Remove this Mac from your entry?" : "Leave the leaderboard?", isPresented: $confirmLeave) {
            Button(client.macs > 1 ? "Remove" : "Leave", role: .destructive) { Task { await client.leave() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            if client.macs > 1 {
                Text("This Mac's word counts are taken off the board. Your other Macs stay on it as \(client.displayName ?? "your entry"). Your history on this Mac stays.")
            } else {
                Text("Your name, word counts, speed and streak are deleted from the board. Your history on this Mac stays.")
            }
        }
    }

    // MARK: Not joined

    private var intro: some View {
        ScrollView {
            VStack(spacing: 0) {
                acrossPsyflow.padding([.horizontal, .top], 20)
                introBody
            }
        }
    }

    private var introBody: some View {
        VStack(spacing: 16) {
                Image(systemName: "trophy")
                    .font(.system(size: 44, weight: .regular))
                    .foregroundStyle(.secondary)
                Text("See how you stack up").font(.title2.bold())
                VStack(spacing: 6) {
                    Text("A public board of Psyflow users ranked by words dictated, time saved, speaking speed and day streak.")
                    Text(LeaderboardClient.summary)
                    Text("Off until you join. Leave any time and your data is deleted from the board.")
                }
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .frame(maxWidth: 440)
                .fixedSize(horizontal: false, vertical: true)

                if client.isAvailable {
                    Button {
                        showJoin = true
                    } label: {
                        Text("Join the leaderboard").padding(.horizontal, 8)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .padding(.top, 4)
                } else {
                    Text("The leaderboard opens soon.")
                        .font(.callout.weight(.medium))
                        .padding(.top, 4)
                }
        }
        .padding(32)
        .frame(maxWidth: .infinity)
        .padding(.top, platform.stats == nil ? 40 : 8)
    }

    // MARK: Across Psyflow

    /// Platform-wide totals. Hidden when the server is unset, unreachable, or too new to show.
    @ViewBuilder
    private var acrossPsyflow: some View {
        if let s = platform.stats {
            VStack(alignment: .leading, spacing: 10) {
                Text("Across Psyflow").font(.headline)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 3), spacing: 12) {
                    PlatformCard(value: StatFormat.count(s.wordsToday ?? 0), label: "Words today", icon: "text.word.spacing")
                    PlatformCard(value: StatFormat.count(s.wordsThisWeek ?? 0), label: "Words this week", icon: "calendar")
                    PlatformCard(value: StatFormat.count(s.wordsAllTime ?? 0), label: "Words all time", icon: "sum")
                    PlatformCard(value: StatFormat.duration(minutes: s.minutesSavedToday ?? 0), label: "Time saved today", icon: "clock")
                    PlatformCard(value: StatFormat.duration(minutes: s.minutesSavedThisWeek ?? 0), label: "Time saved this week",
                                 icon: "clock.badge.checkmark")
                    PlatformCard(value: StatFormat.duration(minutes: s.minutesSavedAllTime ?? 0), label: "Time saved all time",
                                 icon: "hourglass")
                    PlatformCard(value: s.averageWpm.map { "\(StatFormat.wpm(Double($0))) wpm" } ?? "–",
                                 label: "Average speed", icon: "speedometer", detail: speedComparison(average: s.averageWpm))
                    PlatformCard(value: StatFormat.count(s.tokensAllTime ?? 0), label: "Tokens processed", icon: "cpu")
                    PlatformCard(value: StatFormat.money(s.cloudCostSavedUSDAllTime ?? 0), label: "Cloud cost avoided", icon: "cloud")
                    PlatformCard(value: StatFormat.money(s.subscriptionSavedUSDAllTime ?? 0), label: "Subscription cost avoided",
                                 icon: "creditcard")
                }
                Text("Totals from people who share anonymous usage stats.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    /// Uses this Mac's history only; nothing is sent for it.
    private func speedComparison(average: Int?) -> String? {
        let mine = client.localWPM
        guard mine > 0, let average, average > 0 else { return nil }
        return "You: \(StatFormat.wpm(Double(mine))) wpm · \(PlatformStatsClient.comparison(mine: mine, average: average))"
    }

    // MARK: Joined

    private var board: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if client.removed || (client.me != nil && client.me?.name == nil) {
                removedNotice
            } else {
                content
            }
        }
        .task(id: "\(range.rawValue)/\(sort.rawValue)/\(chipFilter?.query ?? "")") {
            await client.refreshBeforeViewing()
            await client.load(range: range, sort: sort, chip: chipFilter)
        }
    }

    /// One row when the pane is wide enough, otherwise two, so the ⋯ menu never ends up outside
    /// the window.
    private var header: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                rangePicker
                sortPicker
                chipMenu
                Spacer(minLength: 12)
                moreMenu
            }
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 12) {
                    rangePicker
                    Spacer(minLength: 12)
                    moreMenu
                }
                HStack(spacing: 12) {
                    sortPicker
                    chipMenu
                    Spacer(minLength: 0)
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .onChange(of: range) { _, new in
            if !new.sorts.contains(sort) { sort = .words }
        }
    }

    private var rangePicker: some View {
        Picker("Time range", selection: $range) {
            ForEach(LeaderboardRange.allCases) { Text($0.shortLabel).tag($0) }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fixedSize()
        .help("Today, the last 7 or 30 days, year to date, or all time")
    }

    private var sortPicker: some View {
        SortSegments(selection: $sort, enabled: Set(range.sorts))
            .fixedSize()
    }

    private var moreMenu: some View {
            Menu {
                Toggle("Show my chip", isOn: Binding(get: { client.showChip },
                                                     set: { on in Task { await client.setShowChip(on) } }))
                Button("See what's shared…") { showShared = true }
                Button("Add Another Mac…") { showLinkCode = true }
                    .disabled(client.macs >= LeaderboardClient.maxMacs)
                Divider()
                Button(client.macs > 1 ? "Remove This Mac…" : "Leave leaderboard…", role: .destructive) { confirmLeave = true }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("More")
    }

    /// "All Macs", then each chip family on the board; families with several tiers get a submenu.
    private var chipMenu: some View {
        Menu {
            Button("All Macs") { chipFilter = nil }
            if !client.knownChips.isEmpty { Divider() }
            ForEach(client.knownChips, id: \.family) { f in
                if f.tiers.count > 1 {
                    Menu(f.family) {
                        Button("All \(f.family)") { chipFilter = ChipFilter(family: f.family, tier: nil) }
                        Divider()
                        ForEach(f.tiers, id: \.self) { t in
                            Button(ChipInfo(family: f.family, tier: t).label) { chipFilter = ChipFilter(family: f.family, tier: t) }
                        }
                    }
                } else {
                    Button(f.tiers.first.map { ChipInfo(family: f.family, tier: $0).label } ?? f.family) {
                        chipFilter = ChipFilter(family: f.family, tier: f.tiers.first)
                    }
                }
            }
        } label: {
            Label(chipFilter.map { $0.tier == nil ? $0.family : ChipInfo(family: $0.family, tier: $0.tier ?? "").label } ?? "All Macs",
                  systemImage: "cpu")
        }
        .fixedSize()
        .help("Show only Macs with this chip")
    }

    private var content: some View {
        let page = client.page.flatMap { $0.range == range && $0.sort == effectiveSort && $0.filter == chipFilter ? $0 : nil }
        return VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    acrossPsyflow
                    boardBody(page)
                }
                .padding(20)
            }
            if let page, let me = client.me, let rank = me.rank,
               !page.entries.contains(where: { $0.name == client.displayName }) {
                Divider()
                pinnedRow(rank: rank, me: me)
            }
        }
    }

    @ViewBuilder
    private func boardBody(_ page: LeaderboardPage?) -> some View {
        if let page {
            summaryCard(page)
            if page.entries.isEmpty {
                card { placeholder(icon: "trophy", title: "No one on the board yet", detail: emptyDetail, fill: false) }
            } else {
                card {
                    LazyVStack(spacing: 2) {
                        ForEach(page.entries) { row($0, isMe: $0.name == client.displayName) }
                    }
                }
            }
        } else if client.loadFailed && !client.loading {
            card {
                placeholder(icon: "wifi.exclamationmark", title: "Couldn't load the leaderboard",
                            detail: "Check your connection and try again.", fill: false) {
                    Button("Try Again") { Task { await client.load(range: range, sort: sort) } }
                }
            }
        } else {
            HStack(spacing: 10) {
                Spacer()
                ProgressView().controlSize(.small)
                Text("Loading the leaderboard…").foregroundStyle(.secondary)
                Spacer()
            }
            .padding(.vertical, 40)
        }
    }

    private var effectiveSort: LeaderboardSort { range.sorts.contains(sort) ? sort : .words }

    private var emptyDetail: String {
        switch range {
        case .today: return "Nobody has dictated today yet. Check back later."
        default: return "Rankings appear once people start dictating."
        }
    }

    private func summaryCard(_ page: LeaderboardPage) -> some View {
        card {
            HStack(alignment: .center, spacing: 16) {
                Image(systemName: "person.crop.circle").font(.system(size: 26)).foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(client.displayName ?? "").font(.headline)
                        if client.badge == "creator" { CreatorBadge() }
                        if client.showChip { ChipBadge(chip: client.chip) }
                    }
                    if let me = client.me, let rank = me.rank {
                        Text("#\(StatFormat.count(rank)) of \(StatFormat.count(me.total)) · \(range.label)"
                             + (chipFilter.map { " · \($0.tier == nil ? $0.family : ChipInfo(family: $0.family, tier: $0.tier ?? "").label)" } ?? "")
                             + macsNote)
                            .foregroundStyle(.secondary).monospacedDigit()
                    } else {
                        Text("Not ranked \(range == .today ? "today" : range.label.lowercased()) yet" + macsNote)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if let badge = LeaderboardClient.badge(topPercent: client.me?.wpmTopPercent) {
                    Label("\(badge) speed", systemImage: "speedometer")
                        .font(.callout.weight(.medium))
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(Capsule().fill(Color.accentColor.opacity(0.15)))
                        .foregroundStyle(Color.accentColor)
                }
            }
        }
    }

    /// " · 2 Macs" when the entry counts more than this Mac.
    private var macsNote: String { client.macs > 1 ? " · \(client.macs) Macs" : "" }

    private func row(_ e: LeaderboardEntry, isMe: Bool) -> some View {
        HStack(spacing: 12) {
            Text(StatFormat.count(e.rank))
                .font(.system(.body, design: .rounded).weight(e.rank <= 3 ? .bold : .regular))
                .monospacedDigit()
                .foregroundStyle(e.rank <= 3 ? .primary : .secondary)
                .frame(width: 44, alignment: .trailing)
            Text(e.name).fontWeight(isMe ? .semibold : .regular).lineLimit(1)
            if e.badge == "creator" { CreatorBadge() }
            if let chip = e.chip { ChipBadge(chip: chip) }
            if isMe { Text("You").font(.caption).foregroundStyle(.secondary) }
            Spacer()
            Text(value(words: e.words, wpm: e.wpm, streak: e.streak, minutes: e.minutesSaved))
                .monospacedDigit()
                .foregroundStyle(isMe ? .primary : .secondary)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
            .fill(isMe ? Color.accentColor.opacity(0.15) : Color.clear))
    }

    private func pinnedRow(rank: Int, me: LeaderboardMe) -> some View {
        HStack(spacing: 12) {
            Text("You · #\(StatFormat.count(rank))").fontWeight(.semibold).monospacedDigit()
            Text(client.displayName ?? "").foregroundStyle(.secondary).lineLimit(1)
            if me.badge == "creator" { CreatorBadge() }
            Spacer()
            Text(value(words: me.words, wpm: me.wpm, streak: me.streak, minutes: me.minutesSaved)).monospacedDigit()
        }
        .padding(.horizontal, 30)
        .padding(.vertical, 10)
        .background(Color.accentColor.opacity(0.12))
    }

    private func value(words: Int, wpm: Int, streak: Int, minutes: Double?) -> String {
        switch effectiveSort {
        case .words: return "\(StatFormat.count(words)) words"
        case .wpm: return "\(StatFormat.wpm(Double(wpm))) wpm"
        case .streak: return streak == 1 ? "1 day" : "\(StatFormat.count(streak)) days"
        case .time: return StatFormat.duration(minutes: minutes ?? 0)
        }
    }

    private var removedNotice: some View {
        placeholder(icon: "person.crop.circle.badge.xmark", title: "Your name was taken off the leaderboard",
                    detail: "Leave the leaderboard to delete your data. You can join again with a different name.") {
            Button("Leave Leaderboard…") { confirmLeave = true }
        }
    }

    private func placeholder<Actions: View>(icon: String, title: String, detail: String, fill: Bool = true,
                                            @ViewBuilder actions: () -> Actions = { EmptyView() }) -> some View {
        VStack(spacing: 10) {
            Image(systemName: icon).font(.system(size: 34)).foregroundStyle(.secondary)
            Text(title).font(.headline)
            Text(detail).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 360)
            actions()
        }
        .padding(fill ? 32 : 16)
        .frame(maxWidth: .infinity, maxHeight: fill ? .infinity : nil)
    }

    private func card<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12, content: content)
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor)))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.06)))
    }
}

/// Words · Speed · Streak · Time saved, with sorts a range doesn't rank greyed out and explained.
/// A native segmented control, since SwiftUI's can't disable single segments.
struct SortSegments: NSViewRepresentable {
    @Binding var selection: LeaderboardSort
    var enabled: Set<LeaderboardSort>

    func makeNSView(context: Context) -> NSSegmentedControl {
        let c = NSSegmentedControl(labels: LeaderboardSort.allCases.map(\.shortLabel), trackingMode: .selectOne,
                                   target: context.coordinator, action: #selector(Coordinator.changed(_:)))
        c.setAccessibilityLabel("Rank by")
        return c
    }

    func updateNSView(_ c: NSSegmentedControl, context: Context) {
        context.coordinator.parent = self
        for (i, sort) in LeaderboardSort.allCases.enumerated() {
            let on = enabled.contains(sort)
            c.setEnabled(on, forSegment: i)
            c.setToolTip(on ? sort.label : "\(sort.shortLabel) is ranked over 30 days, year to date and all time.", forSegment: i)
        }
        c.selectedSegment = LeaderboardSort.allCases.firstIndex(of: selection) ?? 0
    }

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    final class Coordinator: NSObject {
        var parent: SortSegments
        init(parent: SortSegments) { self.parent = parent }

        @objc func changed(_ sender: NSSegmentedControl) {
            let all = LeaderboardSort.allCases
            guard all.indices.contains(sender.selectedSegment) else { return }
            parent.selection = all[sender.selectedSegment]
        }
    }
}

/// The owner's badge: a gold crown and a quiet "Creator" capsule.
struct CreatorBadge: View {
    private static let gold = Color(red: 0.86, green: 0.66, blue: 0.18)

    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: "crown.fill")
                .font(.caption2)
                .foregroundStyle(Self.gold)
            Text("Creator")
                .font(.caption2.weight(.medium))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 1)
        .background(Capsule().fill(Self.gold.opacity(0.12)))
        .fixedSize()
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Creator")
    }
}

/// A small, quiet capsule with the chip name: "M3 Pro".
struct ChipBadge: View {
    let chip: ChipInfo

    var body: some View {
        Text(chip.label)
            .font(.caption2.weight(.medium))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 6)
            .padding(.vertical, 1)
            .background(Capsule().fill(Color.primary.opacity(0.07)))
            .fixedSize()
    }
}

/// One number in the "Across Psyflow" grid, styled like the Activity page's cards.
private struct PlatformCard: View {
    let value: String
    let label: String
    let icon: String
    var detail: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Image(systemName: icon).font(.system(size: 13, weight: .semibold)).foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 26, weight: .bold, design: .rounded))
                .monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.6)
            Text(label).font(.caption).foregroundStyle(.secondary)
            if let detail {
                Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
            .fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
            .strokeBorder(Color.primary.opacity(0.06)))
    }
}

/// The join sheet in the Leaderboard pane.
struct LeaderboardJoinSheet: View {
    @ObservedObject var client: LeaderboardClient
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        LeaderboardJoinForm(client: client, onJoined: { _ in dismiss() }, onSkip: { dismiss() }, skipTitle: "Cancel")
            .padding(24)
            .frame(minWidth: 440, idealWidth: 480)
    }
}

/// Picking a display name and joining. Standalone, so the pane's sheet and onboarding can
/// both use it. `onJoined` gets the accepted name; `onSkip` (when given) adds a second button.
struct LeaderboardJoinForm: View {
    @ObservedObject var client: LeaderboardClient
    var onJoined: (String) -> Void
    var onSkip: (() -> Void)?
    var skipTitle: String

    @State private var name = ""
    @State private var showChip = true
    @State private var availability: NameAvailability?
    @State private var checking = false
    @State private var joinError: String?
    @State private var showJSON = false
    @State private var linking = false

    /// Pass nil (the default) for the shared client.
    @MainActor init(client: LeaderboardClient? = nil, onJoined: @escaping (String) -> Void,
                    onSkip: (() -> Void)? = nil, skipTitle: String = "Not Now") {
        self.client = client ?? .shared
        self.onJoined = onJoined
        self.onSkip = onSkip
        self.skipTitle = skipTitle
    }

    private var trimmed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var localProblem: NameFilter.Problem? {
        guard !trimmed.isEmpty else { return nil }
        if case .failure(let p) = NameFilter.validate(trimmed) { return p }
        return nil
    }

    private var canJoin: Bool {
        guard client.isAvailable, !trimmed.isEmpty, localProblem == nil, !client.busy else { return false }
        if case .taken = availability { return false }
        if case .invalid = availability { return false }
        return true
    }

    var body: some View {
        if linking {
            LinkThisMacForm(client: client, onLinked: onJoined, onBack: { linking = false })
        } else {
            joinForm
        }
    }

    private var joinForm: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Join the leaderboard").font(.title2.bold())
            Text(LeaderboardClient.summary)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            VStack(alignment: .leading, spacing: 6) {
                TextField("Display name", text: $name)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(join)
                HStack(alignment: .firstTextBaseline) {
                    status
                    Spacer()
                    Text("\(trimmed.count)/\(NameFilter.maxLength)")
                        .font(.caption).monospacedDigit()
                        .foregroundStyle(trimmed.count > NameFilter.maxLength ? Color.red : Color.secondary)
                }
                Text("Shown publicly. Picked once: to change it, leave and join again.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            VStack(alignment: .leading, spacing: 2) {
                Toggle("Show my Mac's chip", isOn: $showChip)
                    .toggleStyle(.checkbox)
                Text("Shows e.g. \u{201C}\(client.chip.label)\u{201D} next to your name.")
                    .font(.caption).foregroundStyle(.secondary)
                    .padding(.leading, 20)
            }

            DisclosureGroup("See what's shared", isExpanded: $showJSON) {
                JSONBlock(json: client.previewJSON(draftName: trimmed, draftShowChip: showChip))
                    .padding(.top, 6)
            }

            if client.showsJoinWindowNotice {
                Label(LeaderboardClient.joinWindowNotice, systemImage: "calendar.badge.clock")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.primary.opacity(0.05)))
            }

            HStack {
                Button("On the leaderboard on another Mac?") { linking = true }
                    .buttonStyle(.link)
                    .help("Add this Mac to your entry with a code from your other Mac")
                Spacer()
                if let onSkip {
                    Button(skipTitle, action: onSkip)
                        .keyboardShortcut(.cancelAction)
                }
                Button("Join", action: join)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canJoin)
            }
        }
        .task(id: trimmed) {
            availability = nil
            joinError = nil
            guard !trimmed.isEmpty, localProblem == nil else { return }
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard !Task.isCancelled else { return }
            checking = true
            let result = await client.checkAvailability(trimmed)
            guard !Task.isCancelled else { return }
            availability = result
            checking = false
        }
    }

    @ViewBuilder
    private var status: some View {
        if let joinError {
            Text(joinError).font(.caption).foregroundStyle(.red)
        } else if !client.isAvailable {
            Text("The leaderboard opens soon.").font(.caption).foregroundStyle(.secondary)
        } else if trimmed.isEmpty {
            Text("Letters, digits and dashes. 3 to 24 characters.").font(.caption).foregroundStyle(.secondary)
        } else if let p = localProblem {
            Text(p.message).font(.caption).foregroundStyle(p == .blocked ? Color.red : Color.orange)
        } else if checking || availability == nil {
            HStack(spacing: 6) {
                ProgressView().controlSize(.mini)
                Text("Checking…").font(.caption).foregroundStyle(.secondary)
            }
        } else {
            switch availability {
            case .available:
                Label("Available", systemImage: "checkmark.circle.fill").font(.caption).foregroundStyle(.green)
            case .taken(let suggestion?):
                HStack(spacing: 4) {
                    Text("Taken. Try").font(.caption).foregroundStyle(.secondary)
                    Button(suggestion) { name = suggestion }
                        .buttonStyle(.link).font(.caption)
                        .help("Use this name")
                }
            case .taken(nil):
                Text("Taken. Try another name.").font(.caption).foregroundStyle(.secondary)
            case .invalid(let message):
                Text(message).font(.caption).foregroundStyle(.red)
            case .unknown, .none:
                Text("Couldn't check right now. You can still try to join.").font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func join() {
        guard canJoin else { return }
        let n = trimmed
        let chip = showChip
        Task {
            switch await client.join(name: n, showChip: chip) {
            case .joined: onJoined(client.displayName ?? n)
            case .taken(let s): availability = .taken(suggestion: s)
            case .invalid(let m), .failed(let m): joinError = m
            }
        }
    }
}

/// Adding this Mac to an entry another Mac is on, with the code that Mac shows.
struct LinkThisMacForm: View {
    @ObservedObject var client: LeaderboardClient
    var onLinked: (String) -> Void
    var onBack: () -> Void

    @State private var code = ""
    @State private var error: String?

    private var valid: Bool { LeaderboardClient.normalizedCode(code) != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Add this Mac to your entry").font(.title2.bold())
            Text("On the Mac that's already on the leaderboard, open Leaderboard, click \u{22EF} and choose Add Another Mac. Type the code it shows here.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            VStack(alignment: .leading, spacing: 6) {
                TextField("Code, like K7P2-XQ9M", text: $code)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(.title3, design: .monospaced))
                    .onSubmit(link)
                if let error {
                    Text(error).font(.caption).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
                } else {
                    Text("Works once, for 10 minutes.").font(.caption).foregroundStyle(.secondary)
                }
            }

            Text("Your entry keeps its name and shows both Macs added together. This Mac sends the same daily counts as joining does, never what you say.")
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if client.showsJoinWindowNotice {
                Label("Unless your entry has your full history, only this Mac's last 30 days are added. Anything before that won't count.",
                      systemImage: "calendar.badge.clock")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.primary.opacity(0.05)))
            }

            HStack {
                Button("Back", action: onBack)
                Spacer()
                Button("Add This Mac", action: link)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!valid || client.busy)
            }
        }
        .onChange(of: code) { _, _ in error = nil }
    }

    private func link() {
        guard valid else { return }
        let c = code
        Task {
            switch await client.link(code: c) {
            case .joined: onLinked(client.displayName ?? "")
            case .invalid(let m), .failed(let m): error = m
            case .taken: error = "That code didn't work."
            }
        }
    }
}

/// Shows a one-time code for adding another Mac to this entry, and how long it lasts.
struct LinkCodeSheet: View {
    @ObservedObject var client: LeaderboardClient
    @Environment(\.dismiss) private var dismiss
    @State private var result: LinkCodeResult?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Add another Mac").font(.title2.bold())
            Text("On your other Mac, open Psyflow \u{203A} Leaderboard, click Join, then \u{201C}On the leaderboard on another Mac?\u{201D} and type this code.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Group {
                switch result {
                case .code(let code, let expires):
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        let left = max(0, Int(expires.timeIntervalSince(context.date)))
                        VStack(alignment: .leading, spacing: 6) {
                            Text(code)
                                .font(.system(size: 34, weight: .semibold, design: .monospaced))
                                .textSelection(.enabled)
                                .foregroundStyle(left > 0 ? .primary : .tertiary)
                            if left > 0 {
                                Text("Works once. Expires in \(left / 60):\(String(format: "%02d", left % 60)).")
                                    .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                            } else {
                                HStack(spacing: 8) {
                                    Text("This code expired.").font(.caption).foregroundStyle(.secondary)
                                    Button("New Code") { Task { await load() } }.buttonStyle(.link).font(.caption)
                                }
                            }
                        }
                    }
                case .failed(let message):
                    Text(message).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
                case nil:
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("Making a code…").foregroundStyle(.secondary)
                    }
                }
            }
            .frame(minHeight: 64, alignment: .leading)

            Text("Both Macs then count as one entry: words and time saved add up day by day, and your streak counts a day you dictated on either. Up to \(LeaderboardClient.maxMacs) Macs.")
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack {
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(minWidth: 440, idealWidth: 480)
        .task { await load() }
    }

    private func load() async {
        result = nil
        result = await client.makeLinkCode()
    }
}

/// A sheet showing one payload exactly as it would be sent.
struct SharedJSONSheet: View {
    let title: String
    let detail: String
    let json: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.title3.bold())
            Text(detail).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            JSONBlock(json: json)
            HStack {
                Button("Copy") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(json, forType: .string)
                }
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(minWidth: 460, idealWidth: 520, minHeight: 320)
    }
}

struct JSONBlock: View {
    let json: String

    var body: some View {
        ScrollView {
            Text(json)
                .font(.system(.caption, design: .monospaced))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
        }
        .frame(minHeight: 120, maxHeight: 260)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
            .fill(Color(nsColor: .textBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
            .strokeBorder(Color.primary.opacity(0.08)))
    }
}
