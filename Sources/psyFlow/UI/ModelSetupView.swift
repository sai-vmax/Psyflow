import SwiftUI

/// Settings section for the AI cleanup model: the tier picked for this Mac, and download, use and
/// delete for each tier the Mac can run.
struct ModelSetupView: View {
    @ObservedObject var manager: ModelManager = .shared
    @AppStorage(SecureMode.key) private var secure = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("We picked \(manager.recommendedTier.name) for your \(manager.ramGB) GB Mac.")
                .font(.callout)
            if secure {
                Text("Secure mode only loads models made in the US or allied countries. Models marked Blocked won't load, and AI cleanup stays off until an allowed one is in use.")
                    .font(.caption).foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let active = manager.activeModel,
               !manager.offeredTiers.contains(where: { manager.isActive($0.kind) }) {
                Text("In use: your own model, \(active.deletingPathExtension().lastPathComponent). "
                     + "Pick a size below to switch.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            ForEach(manager.offeredTiers) { tier in
                Divider()
                row(tier)
            }

            if !manager.engineInstalled {
                Text("The first download also gets the llama.cpp engine (\(size(LlamaEngine.archive.bytes))).")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let error = manager.lastError {
                Text(error).font(.caption).foregroundStyle(.red)
            }
        }
    }

    private func row(_ tier: ModelTier) -> some View {
        let status = manager.status(of: tier.kind)
        let active = manager.isActive(tier.kind)
        return HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(tier.name).font(.headline)
                    Text(tier.model).foregroundStyle(.secondary)
                    if tier.kind == manager.recommendedTier.kind { badge("Recommended") }
                }
                Text(tier.summary).font(.caption)
                Text("\(size(tier.file.bytes)) download · uses about \(tier.memoryGB) GB of memory")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            controls(tier, status: status, active: active)
        }
    }

    @ViewBuilder
    private func controls(_ tier: ModelTier, status: ModelManager.Status, active: Bool) -> some View {
        switch status {
        case .downloading(let fraction):
            ProgressView(value: fraction).frame(width: 90)
            Text("\(Int(fraction * 100))%").monospacedDigit().font(.caption).frame(width: 34, alignment: .trailing)
            Button("Cancel") { manager.cancel() }
        case .verifying:
            ProgressView().controlSize(.small)
            Text("Verifying…").font(.caption).foregroundStyle(.secondary)
        case .ready:
            if secure && !SecureMode.allows(origin: tier.origin) {
                Text("Blocked in Secure mode").font(.caption).foregroundStyle(.secondary)
            } else if active {
                Text("In use").font(.caption).foregroundStyle(.green)
            } else {
                Button("Use") { manager.select(tier.kind) }
            }
            Button("Delete") { manager.delete(tier.kind) }
                .disabled(active)
                .help(active ? "Switch to another model before deleting this one." : "")
        case .notDownloaded(let partial):
            Button(partial > 0 ? "Resume (\(Int(partial * 100))%)" : "Download") { manager.download(tier.kind) }
                .disabled(manager.job != nil)
            if partial > 0 {
                Button("Delete") { manager.delete(tier.kind) }.disabled(manager.job != nil)
            }
        }
    }

    private func badge(_ text: String) -> some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 6).padding(.vertical, 1)
            .background(Capsule().fill(Color.accentColor.opacity(0.15)))
            .foregroundStyle(Color.accentColor)
    }

    private func size(_ bytes: Int64) -> String { ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) }
}
