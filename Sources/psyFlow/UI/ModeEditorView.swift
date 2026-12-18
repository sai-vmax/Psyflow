import SwiftUI
import AppKit

extension Mode: Identifiable { public var id: String { key } }

/// Sheet for editing one mode. Works on a local copy and reports save or delete to the caller.
struct ModeEditorView: View {
    @State private var mode: Mode
    @State private var reps: [RepRow]
    let onSave: (Mode) -> Void
    let onDelete: (String) -> Void
    let onCancel: () -> Void

    private struct RepRow: Identifiable { let id = UUID(); var from: String; var to: String }

    init(mode: Mode, onSave: @escaping (Mode) -> Void, onDelete: @escaping (String) -> Void, onCancel: @escaping () -> Void) {
        var m = mode
        if StylePreset(rawValue: m.style) == nil { m.style = StylePreset.auto.rawValue }
        _mode = State(initialValue: m)
        _reps = State(initialValue: mode.replacements.map { RepRow(from: $0.from, to: $0.to) })
        self.onSave = onSave; self.onDelete = onDelete; self.onCancel = onCancel
    }

    private func listBinding(_ kp: WritableKeyPath<Mode, [String]>) -> Binding<String> {
        Binding(
            get: { mode[keyPath: kp].joined(separator: ", ") },
            set: { mode[keyPath: kp] = $0.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } }
        )
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(mode.name.isEmpty ? "New Profile" : mode.name).font(.headline)
                Spacer()
            }.padding()
            Divider()

            Form {
                Section("Profile") {
                    TextField("Name", text: $mode.name)
                    TextField("Language (e.g. en, auto)", text: $mode.language)
                }
                Section("Activation") {
                    TextField("Apps — bundle IDs, comma-separated", text: listBinding(\.activationApps))
                    TextField("Sites — URL substrings, comma-separated", text: listBinding(\.activationSites))
                }
                Section("Formatting") {
                    Toggle("Smart cleanup — remove filler words (um, uh…) + self-corrections", isOn: $mode.smartCleanup)
                    Toggle("Auto-capitalize first letter", isOn: $mode.autocapitalizeInsert)
                    Toggle("Literal punctuation (spoken → symbols)", isOn: $mode.literalPunctuation)
                    Toggle("Translate to English", isOn: $mode.translateToEnglish)
                    Toggle("Use selected text as LLM context", isOn: $mode.contextFromSelection)
                    Toggle("Command mode — speak an instruction to edit the selection", isOn: $mode.commandMode)
                }
                Section("Writing style") {
                    Picker("Style preset", selection: $mode.style) {
                        ForEach(StylePreset.allCases, id: \.rawValue) { p in
                            Text(p.label).tag(p.rawValue)
                        }
                    }
                    Text(StylePreset(rawValue: mode.style)?.caption ?? "")
                        .font(.caption).foregroundStyle(.secondary)
                    Toggle("Match my voice with AI (~1s)", isOn: $mode.aiTone)
                    Text("Adjusts casing/punctuation to how you actually write in this context, learned "
                         + "from your dictation history. Instant style rules apply either way; this adds "
                         + "a local-LLM pass only when a learned style card exists. Ignored when this "
                         + "profile has an LLM prompt or Command mode — those own the formatting.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Section("LLM prompt — leave empty for no LLM cleanup") {
                    TextEditor(text: $mode.prompt).frame(minHeight: 64).font(.body)
                }
                Section("Vocabulary — comma-separated") {
                    TextField("e.g. Psyflow, Kubernetes, Acme", text: listBinding(\.vocabulary))
                    Button { importCSV() } label: { Label("Import CSV…", systemImage: "square.and.arrow.down") }
                        .help("One term per line → vocabulary; \"from,to\" rows → replacements")
                }
                Section("Attached script — runs on the result when enabled") {
                    Toggle("Enable script", isOn: $mode.scriptEnabled)
                    TextEditor(text: $mode.script).frame(minHeight: 48).font(.system(.body, design: .monospaced))
                    Text("Gets the text on stdin and in $PSYFLOW_TEXT; anything it prints to stdout replaces the result.")
                        .font(.caption).foregroundStyle(.secondary)
                }

                Section("Replacements") {
                    ForEach($reps) { $row in
                        HStack {
                            TextField("from", text: $row.from)
                            Image(systemName: "arrow.right").foregroundStyle(.secondary)
                            TextField("to", text: $row.to)
                            Button { reps.removeAll { $0.id == row.id } } label: { Image(systemName: "minus.circle") }
                                .buttonStyle(.borderless)
                        }
                    }
                    Button { reps.append(RepRow(from: "", to: "")) } label: { Label("Add replacement", systemImage: "plus") }
                }
            }
            .formStyle(.grouped)

            Divider()
            HStack {
                if mode.key != "default" {
                    Button(role: .destructive) { onDelete(mode.key) } label: { Text("Delete") }
                }
                Spacer()
                Button("Cancel") { onCancel() }
                Button("Save") { onSave(cleaned()) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(mode.name.trimmingCharacters(in: .whitespaces).isEmpty)
            }.padding()
        }
        .frame(width: 540, height: 580)
    }

    /// Merges a CSV into the editor: single-column rows become vocabulary, "from,to" rows replacements.
    private func importCSV() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.commaSeparatedText, .plainText]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url,
              let content = try? String(contentsOf: url, encoding: .utf8) else { return }
        var vocab = mode.vocabulary
        for raw in content.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.lowercased() == "from,to" { continue }
            let parts = line.split(separator: ",", maxSplits: 1).map {
                $0.trimmingCharacters(in: CharacterSet(charactersIn: " \""))
            }
            if parts.count == 2, !parts[0].isEmpty {
                reps.append(RepRow(from: parts[0], to: parts[1]))
            } else if let term = parts.first, !term.isEmpty, !vocab.contains(term) {
                vocab.append(term)
            }
        }
        mode.vocabulary = vocab
    }

    private func cleaned() -> Mode {
        var m = mode
        m.replacements = reps.filter { !$0.from.isEmpty }.map { Replacement(from: $0.from, to: $0.to) }
        m.type = m.prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "voice" : "super"
        return m
    }
}
