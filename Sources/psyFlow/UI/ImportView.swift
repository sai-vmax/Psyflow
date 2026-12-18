import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Lists the other dictation apps found on this Mac and imports their dictionary, replacements and
/// snippets. Nothing the user already has is removed or changed.
struct ImportView: View {
    let settings: GlobalSettings
    /// Called after a successful import so the caller can refresh its lists.
    var onImported: () -> Void = {}
    /// Shows a Done button when set, for use in a sheet.
    var onClose: (() -> Void)? = nil

    @State private var previews: [DictationImporter.ImportPreview] = []
    @State private var selectedID: String?
    @State private var scanning = true
    @State private var checkedDocuments = false
    @State private var status: String?

    private var selected: DictationImporter.ImportPreview? { previews.first { $0.id == selectedID } }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Import from another dictation app").font(.title3.bold())
            Text("Copies your vocabulary, replacements and snippets. Anything you already have stays as it is.")
                .font(.callout).foregroundStyle(.secondary)

            sourceList

            if let p = selected { previewList(p) }

            if let status {
                Text(status).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
            }

            HStack {
                if !checkedDocuments {
                    Button("Check Documents for Superwhisper") { Task { await scan(includeDocuments: true) } }
                        .help("Superwhisper keeps its settings in your Documents folder; macOS may ask once for access.")
                }
                Button("Choose File…") { chooseFile() }
                    .help("Superwhisper settings.json, Handy settings_store.json, a VoiceInk dictionary "
                          + "export or backup, or a Wispr Flow import file")
                Spacer()
                if let onClose { Button("Done", action: onClose) }
                Button("Import") { runImport() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(selected?.isEmpty ?? true)
            }
        }
        .padding(20)
        .frame(minWidth: 480, minHeight: 420, alignment: .topLeading)
        .task { await scan() }
    }

    @ViewBuilder private var sourceList: some View {
        if scanning {
            HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Looking for other apps…") }
                .foregroundStyle(.secondary)
        } else if previews.isEmpty {
            Text("No Superwhisper, Wispr Flow, VoiceInk or Handy data found on this Mac. "
                 + "Use Choose File… if you have an export.")
                .font(.callout).foregroundStyle(.secondary)
        } else {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(previews) { p in
                    Button { selectedID = p.id; status = nil } label: {
                        HStack(spacing: 8) {
                            Image(systemName: p.id == selectedID ? "largecircle.fill.circle" : "circle")
                                .foregroundStyle(p.id == selectedID ? Color.accentColor : .secondary)
                            Text(p.source).fontWeight(.medium)
                            Text("— \(p.summary)").foregroundStyle(.secondary)
                            Spacer()
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(p.origin.path)
                }
            }
        }
    }

    private func previewList(_ p: DictationImporter.ImportPreview) -> some View {
        List {
            if !p.vocabulary.isEmpty {
                Section(DictationImporter.ImportPreview.count(p.vocabulary.count, "term").capitalized) {
                    ForEach(p.vocabulary.prefix(200), id: \.self) { Text($0) }
                    more(p.vocabulary.count)
                }
            }
            if !p.replacements.isEmpty {
                Section(DictationImporter.ImportPreview.count(p.replacements.count, "replacement").capitalized) {
                    ForEach(Array(p.replacements.prefix(200).enumerated()), id: \.offset) { _, r in
                        HStack {
                            Text(r.from)
                            Image(systemName: "arrow.right").font(.caption).foregroundStyle(.tertiary)
                            Text(r.to.isEmpty ? "(removed)" : r.to).foregroundStyle(.secondary)
                        }
                        .lineLimit(1)
                    }
                    more(p.replacements.count)
                }
            }
            if !p.snippets.isEmpty {
                Section(DictationImporter.ImportPreview.count(p.snippets.count, "snippet").capitalized) {
                    ForEach(Array(p.snippets.prefix(200).enumerated()), id: \.offset) { _, s in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(s.trigger)
                            Text(s.replacement).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                        }
                    }
                    more(p.snippets.count)
                }
            }
        }
        .listStyle(.inset)
        .frame(minHeight: 180)
    }

    @ViewBuilder private func more(_ total: Int) -> some View {
        if total > 200 {
            Text("and \(total - 200) more").font(.caption).foregroundStyle(.secondary)
        }
    }

    // MARK: Actions

    private func scan(includeDocuments: Bool = false) async {
        if includeDocuments { checkedDocuments = true }
        // Copying a large database can take a moment; keep it off the main thread.
        let found = await Task.detached(priority: .userInitiated) {
            DictationImporter.detect(includeDocuments: includeDocuments)
        }.value
        previews = found
        selectedID = found.first(where: { !$0.isEmpty })?.id ?? found.first?.id
        scanning = false
    }

    private func chooseFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json, .commaSeparatedText]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let p = try DictationImporter.preview(fileAt: url)
            previews.removeAll { $0.id == p.id }
            previews.append(p)
            selectedID = p.id
            status = p.isEmpty ? "Nothing to import in \(url.lastPathComponent)." : nil
        } catch {
            status = error.localizedDescription
        }
    }

    private func runImport() {
        guard let p = selected else { return }
        let r = DictationImporter.apply(p, to: settings)
        typealias P = DictationImporter.ImportPreview
        if r.added == 0 {
            status = "Nothing new from \(p.source). You already have all of it."
        } else {
            var parts: [String] = []
            if r.addedTerms > 0 { parts.append(P.count(r.addedTerms, "term")) }
            if r.addedReplacements > 0 { parts.append(P.count(r.addedReplacements, "replacement")) }
            if r.addedSnippets > 0 { parts.append(P.count(r.addedSnippets, "snippet")) }
            status = "Added " + parts.joined(separator: ", ") + " from \(p.source)."
                + (r.skipped > 0 ? " Skipped \(r.skipped) you already had." : "")
            onImported()
        }
    }
}
