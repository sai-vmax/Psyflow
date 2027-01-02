import AppKit
import Carbon.HIToolbox   // for kVK_* key codes

/// Push-to-talk and tap-to-toggle on a single configurable modifier key. Carbon hotkeys can't catch
/// bare modifiers, so this uses a listen-only CGEventTap on `flagsChanged`. Press and release come
/// from the generic modifier flag, since device-specific bits vary by keyboard; the key itself is
/// matched by keycode.
///
/// Holding the key past `holdThreshold` records until release. A quick tap toggles recording on
/// until the next tap. In learning mode the next modifier pressed becomes the key. Requires
/// Accessibility permission.
final class HotkeyManager {
    var onStart: (() -> Void)?
    var onStopAndProcess: (() -> Void)?
    var onCancel: (() -> Void)?
    var onLearned: ((String) -> Void)?   // receives the new key's name

    private(set) var keyCode: Int64
    /// Press duration separating push-to-talk from tap-to-toggle. Persisted.
    var holdThreshold: CFTimeInterval {
        didSet { UserDefaults.standard.set(holdThreshold, forKey: Self.holdKey) }
    }
    var debugKeys = false

    private var tap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var keyIsDown = false
    private var downTime: CFTimeInterval = 0
    private var toggledOn = false
    private var learning = false
    private(set) var isArmed = false
    private var loggedNotArmed = false   // the arm-retry loop warns once, not every tick

    private static let defaultsKey = "pttKeyCode"
    private static let holdKey = "holdThreshold"
    /// Command, Option, Control, Shift and fn flags; any of them set counts as a press.
    private static let anyModifierMask: UInt64 = 0x10_0000 | 0x08_0000 | 0x04_0000 | 0x02_0000 | 0x80_0000

    init() {
        let saved = UserDefaults.standard.integer(forKey: Self.defaultsKey)
        keyCode = saved != 0 ? Int64(saved) : Int64(kVK_RightOption)
        let h = UserDefaults.standard.double(forKey: Self.holdKey)
        holdThreshold = h > 0 ? h : 0.30
    }

    func isTrusted() -> Bool { AXIsProcessTrusted() }
    func promptForAccessibility() {
        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(opts)
    }

    /// Binds and persists the next modifier key pressed.
    func startLearning() { learning = true; Log.info("learning PTT key — press & hold the key you want…") }

    var currentKeyName: String { Self.keyName(keyCode) }

    static func keyName(_ kc: Int64) -> String {
        switch Int(kc) {
        case kVK_RightCommand: return "Right ⌘";  case kVK_Command: return "Left ⌘"
        case kVK_RightOption:  return "Right ⌥";  case kVK_Option:  return "Left ⌥"
        case kVK_RightControl: return "Right ⌃";  case kVK_Control: return "Left ⌃"
        case kVK_RightShift:   return "Right ⇧";  case kVK_Shift:   return "Left ⇧"
        case kVK_Function:     return "fn"
        default:               return "key \(kc)"
        }
    }

    /// Generic CGEventFlags bit for a modifier keycode, set while either side of that modifier is down.
    private func genericMask(for kc: Int64) -> UInt64 {
        switch Int(kc) {
        case kVK_Command, kVK_RightCommand: return 0x10_0000   // maskCommand
        case kVK_Option,  kVK_RightOption:  return 0x08_0000   // maskAlternate
        case kVK_Control, kVK_RightControl: return 0x04_0000   // maskControl
        case kVK_Shift,   kVK_RightShift:   return 0x02_0000   // maskShift
        case kVK_Function:                  return 0x80_0000   // maskSecondaryFn
        default:                            return 0x08_0000
        }
    }

    func start() -> Bool {
        if isArmed { return true }
        guard AXIsProcessTrusted() else {
            if !loggedNotArmed {   // called repeatedly by the arm-retry timer
                Log.warn("Accessibility not granted yet — hotkey not armed (polling until granted)")
                loggedNotArmed = true
            }
            return false
        }
        let mask: CGEventMask = (1 << CGEventType.flagsChanged.rawValue) | (1 << CGEventType.keyDown.rawValue)
        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap,
                                          options: .listenOnly, eventsOfInterest: mask,
                                          callback: { _, type, event, userInfo in
            if let userInfo {
                Unmanaged<HotkeyManager>.fromOpaque(userInfo).takeUnretainedValue().handle(type: type, event: event)
            }
            return Unmanaged.passUnretained(event)
        }, userInfo: selfPtr) else {
            Log.error("failed to create event tap"); return false
        }
        self.tap = tap
        runLoopSource = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetCurrent(), runLoopSource, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        isArmed = true
        loggedNotArmed = false   // warn again if access is later revoked
        Log.info("push-to-talk ARMED on \(currentKeyName) (keyCode=\(keyCode), hold=PTT, tap=toggle)")
        return true
    }

    private func handle(type: CGEventType, event: CGEvent) {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }; return
        }
        if type == .keyDown, event.getIntegerValueField(.keyboardEventKeycode) == Int64(kVK_Escape),
           (keyIsDown || toggledOn) {
            keyIsDown = false; toggledOn = false
            DispatchQueue.main.async { self.onCancel?() }
            return
        }
        guard type == .flagsChanged,
              event.getIntegerValueField(.eventSourceUserData) != TextInserter.syntheticEventTag else { return }
        let kc = event.getIntegerValueField(.keyboardEventKeycode)
        let raw = event.flags.rawValue
        if debugKeys { Log.info("flagsChanged kc=\(kc) raw=0x\(String(raw, radix: 16))") }

        // Learning mode binds the first modifier press, ignoring releases.
        if learning {
            if (raw & Self.anyModifierMask) != 0 {
                keyCode = kc
                UserDefaults.standard.set(Int(kc), forKey: Self.defaultsKey)
                learning = false; keyIsDown = false; toggledOn = false
                Log.info("PTT key set to \(currentKeyName) (kc=\(kc))")
                DispatchQueue.main.async { self.onLearned?(self.currentKeyName) }
            }
            return
        }

        guard kc == keyCode else { return }
        let pressed = (raw & genericMask(for: keyCode)) != 0
        let now = CACurrentMediaTime()

        if pressed && !keyIsDown {
            keyIsDown = true; downTime = now
            if !toggledOn { DispatchQueue.main.async { self.onStart?() } }
        } else if !pressed && keyIsDown {
            keyIsDown = false
            let held = now - downTime
            if toggledOn {
                toggledOn = false
                DispatchQueue.main.async { self.onStopAndProcess?() }
            } else if held >= holdThreshold {
                DispatchQueue.main.async { self.onStopAndProcess?() }
            } else {
                toggledOn = true
            }
        }
    }

    func stop() {
        if let tap { CGEvent.tapEnable(tap: tap, enable: false) }
        if let runLoopSource { CFRunLoopRemoveSource(CFRunLoopGetCurrent(), runLoopSource, .commonModes) }
        tap = nil; runLoopSource = nil
    }

    deinit { stop() }
}
