import AppKit

// `psyFlow --selftest`: headless self-test, no GUI or permissions.
if CommandLine.arguments.contains("--selftest") {
    SelfTest.runAndExit()
}

// `psyFlow --probe <modeKey> "text" [hint]`: run the text pipeline only.
if let i = CommandLine.arguments.firstIndex(of: "--probe") {
    let args = CommandLine.arguments
    guard args.count > i + 2 else { print("usage: psyFlow --probe <modeKey> \"text\" [hint]"); exit(2) }
    Probe.runAndExit(modeKey: args[i + 1], text: args[i + 2], hint: args.count > i + 3 ? args[i + 3] : nil)
}

// `psyFlow --abtest <count> <out.jsonl>`: compare transcript modes over saved recordings.
if let i = CommandLine.arguments.firstIndex(of: "--abtest") {
    let args = CommandLine.arguments
    guard args.count > i + 2, let n = Int(args[i + 1]) else { print("usage: psyFlow --abtest <count> <out.jsonl>"); exit(2) }
    ABTest.runAndExit(count: n, outPath: args[i + 2])
}

// `psyFlow --sttprobe <modeKey> <a.wav> [b.wav …]`: transcribe WAV files.
if let i = CommandLine.arguments.firstIndex(of: "--sttprobe") {
    let args = CommandLine.arguments
    guard args.count > i + 2 else { print("usage: psyFlow --sttprobe <modeKey> <a.wav> [b.wav …]"); exit(2) }
    ABTest.probeFilesAndExit(modeKey: args[i + 1], paths: Array(args[(i + 2)...]))
}

// `psyFlow --screenshots <dir>`: README screenshots of the main window, drawn off screen from demo data.
if let i = CommandLine.arguments.firstIndex(of: "--screenshots") {
    let args = CommandLine.arguments
    guard args.count > i + 1 else { print("usage: psyFlow --screenshots <dir>"); exit(2) }
    MainActor.assumeIsolated { Screenshots.runAndExit(outDir: args[i + 1]) }
}

// `psyFlow --cleanup-eval <model.gguf> <cases.jsonl> <out.jsonl>`: compare cleanup models on fixed cases.
if let i = CommandLine.arguments.firstIndex(of: "--cleanup-eval") {
    let args = CommandLine.arguments
    guard args.count > i + 3 else { print("usage: psyFlow --cleanup-eval <model.gguf> <cases.jsonl> <out.jsonl>"); exit(2) }
    CleanupEval.runAndExit(model: args[i + 1], casesPath: args[i + 2], outPath: args[i + 3])
}

// The NSApplication lifecycle is driven manually so this runs both as a bare SwiftPM executable
// and inside the packaged .app.

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)  // Dock icon and main window, plus the menu-bar item
app.run()
