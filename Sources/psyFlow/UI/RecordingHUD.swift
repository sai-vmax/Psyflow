import AppKit
import SwiftUI

/// Floating capsule near the bottom of the screen showing a live waveform while recording and a
/// spinner while transcribing. The panel never becomes key or main, so focus stays in the target
/// text field and insertion keeps working. It is also click-through.
final class RecordingHUD {
    private let model = HUDModel()
    private var panel: NSPanel?
    private var timer: Timer?
    private var startTime: CFTimeInterval = 0
    private var noticeHide: DispatchWorkItem?

    // MARK: State

    func update(for state: DictationController.State) {
        switch state {
        case .recording:  begin()
        case .processing: process()
        case .idle:       if model.phase != .notice { hide() }
        }
    }

    func setLevel(_ level: Float) { model.pushLevel(level) }

    /// Shows a short message in the capsule for a few seconds ("No sound from …", "Copied to clipboard …").
    func showNotice(_ text: String) {
        ensurePanel()
        timer?.invalidate(); timer = nil
        model.message = text
        model.phase = .notice
        show()
        noticeHide?.cancel()
        let work = DispatchWorkItem { [weak self] in
            if self?.model.phase == .notice { self?.hide() }
        }
        noticeHide = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.2, execute: work)
    }

    // MARK: Phases

    private func begin() {
        ensurePanel()
        noticeHide?.cancel()
        model.reset()
        model.phase = .recording
        startTime = CACurrentMediaTime()
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            guard let self else { return }
            self.model.elapsed = CACurrentMediaTime() - self.startTime
        }
        show()
    }

    private func process() {
        ensurePanel()
        model.phase = .processing
        timer?.invalidate(); timer = nil
        show()
    }

    private func hide() {
        timer?.invalidate(); timer = nil
        guard let panel else { model.phase = .hidden; return }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.22
            panel.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            // Skip if a new recording started during the fade.
            if self?.model.phase != .recording && self?.model.phase != .notice {
                panel.orderOut(nil)
                self?.model.phase = .hidden
            }
        })
    }

    // MARK: Panel

    private func ensurePanel() {
        if panel != nil { return }
        let size = NSSize(width: 264, height: 64)
        let p = NonKeyPanel(contentRect: NSRect(origin: .zero, size: size),
                            styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        p.isFloatingPanel = true
        p.level = .statusBar
        p.backgroundColor = .clear
        p.isOpaque = false
        p.hasShadow = false
        p.ignoresMouseEvents = true                 // click-through
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        p.hidesOnDeactivate = false
        let host = NSHostingView(rootView: HUDView(model: model))
        host.frame = NSRect(origin: .zero, size: size)
        p.contentView = host
        panel = p
    }

    private func show() {
        guard let panel else { return }
        if let screen = NSScreen.main {
            let vf = screen.visibleFrame
            let size = panel.frame.size
            let origin = NSPoint(x: vf.midX - size.width / 2, y: vf.minY + 96)
            panel.setFrameOrigin(origin)
        }
        panel.alphaValue = 1
        panel.orderFrontRegardless()                // show without activating the app
    }
}

/// A panel that refuses key/main status so it can float over other apps without stealing focus.
private final class NonKeyPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

// MARK: - Model

final class HUDModel: ObservableObject {
    enum Phase { case recording, processing, notice, hidden }

    @Published var phase: Phase = .hidden
    @Published var levels: [CGFloat] = Array(repeating: 0.05, count: 26)
    @Published var elapsed: TimeInterval = 0
    @Published var message: String = ""

    /// Appends a level sample on the right so the waveform scrolls left.
    func pushLevel(_ level: Float) {
        guard phase == .recording else { return }
        levels.removeFirst()
        levels.append(CGFloat(max(0, min(1, level))))
    }

    func reset() {
        levels = Array(repeating: 0.05, count: 26)
        elapsed = 0
    }
}

// MARK: - View

struct HUDView: View {
    @ObservedObject var model: HUDModel

    var body: some View {
        HStack(spacing: 12) {
            if model.phase == .notice {
                Image(systemName: "info.circle.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.9))
                Text(model.message)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            } else {
                statusDot
                content
                Spacer(minLength: 0)
                Text(model.phase == .processing ? "Transcribing…" : timeString)
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.white.opacity(0.8))
            }
        }
        .padding(.horizontal, 16)
        .frame(width: 264, height: 64)
        .background(
            RoundedRectangle(cornerRadius: 19, style: .continuous)
                .fill(Color.black.opacity(0.84))
                .overlay(
                    RoundedRectangle(cornerRadius: 19, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.09), lineWidth: 1)
                )
                .shadow(color: .black.opacity(0.4), radius: 14, y: 5)
        )
    }

    private var statusDot: some View {
        Circle()
            .fill(model.phase == .processing ? Color.orange : Color.red)
            .frame(width: 9, height: 9)
            .shadow(color: (model.phase == .processing ? Color.orange : Color.red).opacity(0.8), radius: 4)
    }

    @ViewBuilder private var content: some View {
        switch model.phase {
        case .recording:  waveform
        case .processing: ProgressView().controlSize(.small).tint(.white)
        case .notice, .hidden: EmptyView()
        }
    }

    private var waveform: some View {
        HStack(alignment: .center, spacing: 3) {
            ForEach(model.levels.indices, id: \.self) { i in
                Capsule()
                    .fill(Color.white.opacity(0.92))
                    .frame(width: 3, height: 4 + model.levels[i] * 30)
            }
        }
        .frame(height: 36)
        .animation(.linear(duration: 0.06), value: model.levels)
    }

    private var timeString: String {
        let t = Int(model.elapsed)
        return String(format: "%d:%02d", t / 60, t % 60)
    }
}
