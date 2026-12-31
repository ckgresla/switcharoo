import AppKit
import ApplicationServices
import Carbon.HIToolbox
import ServiceManagement

// MARK: - Hotkey plumbing ------------------------------------------------------
extension Notification.Name {
    static let switcharooHotkey = Notification.Name("switcharooHotkey")
}

/// Global Cmd+Tab interceptor. Carbon's RegisterEventHotKey can't claim
/// Cmd+Tab — the system app switcher consumes it first. CGEventTap at the
/// session level sees the keyDown *before* the system does and can swallow
/// it. Requires Accessibility permission (which we already require).
private var switcharooEventTap: CFMachPort?

func installCmdTabTap() {
    guard switcharooEventTap == nil else { return }  // already installed
    guard AXIsProcessTrusted() else {
        // The AX grant usually lands *after* first launch (the user is in
        // System Settings while we're already running). Poll until it
        // appears so Cmd+Tab starts working without a relaunch.
        switcharooLog("CGEventTap: AX not trusted yet; retrying in 3s")
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) {
            installCmdTabTap()
        }
        return
    }
    let mask = CGEventMask(1 << CGEventType.keyDown.rawValue)
    let callback: CGEventTapCallBack = { _, type, event, _ in
        // macOS can disable the tap if our callback is too slow; just re-enable.
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap = switcharooEventTap {
                CGEvent.tapEnable(tap: tap, enable: true)
            }
            return Unmanaged.passUnretained(event)
        }
        guard type == .keyDown else { return Unmanaged.passUnretained(event) }
        if AppShortcuts.shared.capturingKeys {
            // Deliver recording keystrokes before macOS consumes Cmd-Tab/Space.
            if let copy = event.copy() {
                DispatchQueue.main.async {
                    guard let recorder = NSApp.keyWindow?.firstResponder as? WMRecorderButton, recorder.recording,
                        let key = NSEvent(cgEvent: copy)
                    else { return }
                    recorder.keyDown(with: key)
                }
            }
            return nil
        }
        guard let shift = AppShortcuts.shared.quickDirection(event) else { return Unmanaged.passUnretained(event) }
        let id: UInt32 = shift ? HK_QUICK_REVERSE : HK_QUICK_FORWARD
        DispatchQueue.main.async {
            NotificationCenter.default.post(
                name: .switcharooHotkey, object: nil, userInfo: ["id": id])
        }
        return nil  // swallow — system app switcher never sees this
    }
    // The tap runs on its own thread with its own runloop. A session-level
    // tap sees EVERY keyDown in the login session; if its runloop lived on
    // the main thread, any main-thread stall (e.g. a slow AX call into a
    // busy app) would stall keyboard delivery system-wide until macOS
    // disables the tap — which the callback above then re-enables, freezing
    // input in waves. A dedicated thread keeps event delivery independent
    // of whatever the app is doing.
    let thread = Thread {
        guard
            let tap = CGEvent.tapCreate(
                tap: .cgSessionEventTap,
                place: .headInsertEventTap,
                options: .defaultTap,
                eventsOfInterest: mask,
                callback: callback,
                userInfo: nil)
        else {
            switcharooLog("CGEvent.tapCreate failed")
            return
        }
        switcharooEventTap = tap
        let src = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetCurrent(), src, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        switcharooLog("CGEventTap installed — Cmd+Tab now opens switcharoo")
        CFRunLoopRun()
    }
    thread.name = "switcharoo-eventtap"
    thread.qualityOfService = .userInteractive
    thread.start()
}

let HK_FORWARD: UInt32 = 1  // Opt+Tab — search mode forward
let HK_REVERSE: UInt32 = 2  // Opt+Shift+Tab — search mode reverse
let HK_QUICK_FORWARD: UInt32 = 3  // Cmd+Tab — quick mode forward
let HK_QUICK_REVERSE: UInt32 = 4  // Cmd+Shift+Tab — quick mode reverse
let DISPLAY_LIMIT = 12
