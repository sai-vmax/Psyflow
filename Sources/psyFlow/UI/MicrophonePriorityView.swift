import SwiftUI

/// Ordered microphone list with automatic fallback. Each row is a separate view, so it sits inside
/// a `Form` `Section` or any stack.
struct MicrophonePriorityView: View {
    @ObservedObject var prefs: MicrophonePreferences
    @State private var devices: [MicDevice] = []
    @State private var current: MicrophoneManager.Resolution?

    init(prefs: MicrophonePreferences = .shared) {
        self.prefs = prefs
    }

    var body: some View {
        Group {
            if prefs.priority.isEmpty {
                Text("No microphones listed. Psyflow picks one automatically.")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(Array(prefs.priority.enumerated()), id: \.element) { index, uid in
                    priorityRow(index: index, uid: uid)
                }
            }

            if !available.isEmpty {
                ForEach(available, id: \.id) { dev in
                    HStack {
                        Text(dev.name)
                        TransportTag(transport: dev.transport)
                        Spacer()
                        Button("Add") { if let uid = dev.uid { prefs.add(uid) } }
                    }
                }
            }

            Toggle("Avoid Bluetooth microphones unless chosen", isOn: $prefs.avoidBluetooth)

            Text(footnote)
                .font(.caption).foregroundStyle(.secondary)
        }
        .onAppear(perform: refresh)
        .onReceive(NotificationCenter.default.publisher(for: .micDevicesChanged)) { _ in refresh() }
        .onChange(of: prefs.priority) { _, _ in refresh() }
        .onChange(of: prefs.avoidBluetooth) { _, _ in refresh() }
    }

    private func priorityRow(index: Int, uid: String) -> some View {
        let dev = devices.first { $0.uid == uid }
        let connected = dev?.isAlive ?? false
        return HStack {
            Text("\(index + 1).").monospacedDigit().foregroundStyle(.secondary)
            Text(dev?.name ?? prefs.names[uid] ?? uid)
                .foregroundStyle(connected ? .primary : .secondary)
            if let dev { TransportTag(transport: dev.transport) }
            if !connected {
                Text("Not connected").font(.caption).foregroundStyle(.secondary)
            } else if current?.device.uid == uid {
                Text("In use").font(.caption).foregroundStyle(.green)
            }
            Spacer()
            Button { prefs.move(uid, by: -1) } label: { Image(systemName: "chevron.up") }
                .disabled(index == 0)
                .help("Move up")
            Button { prefs.move(uid, by: 1) } label: { Image(systemName: "chevron.down") }
                .disabled(index == prefs.priority.count - 1)
                .help("Move down")
            Button { prefs.remove(uid) } label: { Image(systemName: "minus.circle") }
                .help("Remove")
        }
        .buttonStyle(.borderless)
    }

    /// Connected inputs not yet in the list.
    private var available: [MicDevice] {
        devices.filter { $0.uid != nil && !prefs.priority.contains($0.uid!) }
    }

    private var footnote: String {
        let next = current.map { "Next recording uses \($0.device.name). " } ?? ""
        return next + "The first connected microphone in the list is used. With none connected, "
            + "a built-in, USB or wired microphone is preferred, and virtual devices are skipped."
    }

    private func refresh() {
        devices = MicrophoneManager.currentInputDevices()
        prefs.rememberNames(devices)
        current = MicrophoneManager.resolveInput(prefs)
    }
}

private struct TransportTag: View {
    let transport: MicTransport

    var body: some View {
        Text(transport.label)
            .font(.caption2)
            .padding(.horizontal, 5).padding(.vertical, 1)
            .background(Capsule().fill(color.opacity(0.18)))
    }

    private var color: Color {
        switch transport {
        case .bluetooth: return .blue
        case .builtIn: return .gray
        case .usb, .wired: return .green
        case .virtual: return .orange
        case .other: return .secondary
        }
    }
}
