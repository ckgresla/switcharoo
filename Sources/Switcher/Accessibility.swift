import AppKit
import ApplicationServices
import Carbon.HIToolbox
import ServiceManagement

// MARK: - Private AX bridge ----------------------------------------------------
// _AXUIElementGetWindow: undocumented but stable since 10.5. Used to match a
// CGWindowID (what CGWindowListCopyWindowInfo gives us) to an AXUIElement
// (what we need to raise via Accessibility). Without this we can only activate
// apps, not specific windows.
private typealias AXGetWindowFn =
    @convention(c) (AXUIElement, UnsafeMutablePointer<CGWindowID>) -> AXError

private let axGetWindow: AXGetWindowFn? = {
    // Try RTLD_DEFAULT (already-loaded libraries) first.
    let RTLD_DEFAULT = UnsafeMutableRawPointer(bitPattern: -2)
    if let p = dlsym(RTLD_DEFAULT, "_AXUIElementGetWindow") {
        return unsafeBitCast(p, to: AXGetWindowFn.self)
    }
    // Fallback: explicitly dlopen HIServices where the symbol lives.
    let path =
        "/System/Library/Frameworks/ApplicationServices.framework/Frameworks/HIServices.framework/HIServices"
    if let handle = dlopen(path, RTLD_LAZY),
        let p = dlsym(handle, "_AXUIElementGetWindow")
    {
        return unsafeBitCast(p, to: AXGetWindowFn.self)
    }
    return nil
}()

/// Per-app AX element with a short messaging timeout. The default AX timeout
/// is ~6 seconds per request; one hung or busy app would otherwise stall
/// every listWindows() / title poll for seconds at a time.
func axApp(_ pid: pid_t) -> AXUIElement {
    let elem = AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(elem, 0.25)
    return elem
}

/// Fetch related attributes in one cross-process round trip. AX represents
/// unsupported attributes as AXValue errors within an otherwise valid reply.
func axValues(_ element: AXUIElement, _ keys: [String]) -> [String: AnyObject] {
    var array: CFArray?
    let result = AXUIElementCopyMultipleAttributeValues(element, keys as CFArray, [], &array)
    var values = [String: AnyObject]()
    if result == .success, let list = array as? [AnyObject], list.count == keys.count {
        for (key, value) in zip(keys, list) {
            if CFGetTypeID(value) == AXValueGetTypeID(), AXValueGetType(value as! AXValue) == .axError { continue }
            if !(value is NSNull) { values[key] = value }
        }
    } else if result == .notImplemented || result == .attributeUnsupported {
        for key in keys {
            var value: CFTypeRef?
            if AXUIElementCopyAttributeValue(element, key as CFString, &value) == .success { values[key] = value }
        }
    }
    return values
}
func axID(_ window: AXUIElement) -> CGWindowID? {
    var id: CGWindowID = 0
    guard axGetWindow?(window, &id) == .success, id != 0 else { return nil }
    return id
}
/// AXWindows may only cover the current Space. Books, for example, can
/// publish its fullscreen reader only through AXMainWindow and AXFocusedWindow.
func axWindows(_ pid: pid_t) -> [AXUIElement]? {
    let values = axValues(axApp(pid), [kAXWindowsAttribute, kAXMainWindowAttribute, kAXFocusedWindowAttribute])
    let listed = values[kAXWindowsAttribute] as? [AXUIElement]
    var windows = listed ?? []
    for key in [kAXMainWindowAttribute, kAXFocusedWindowAttribute] {
        guard let value = values[key], CFGetTypeID(value) == AXUIElementGetTypeID(),
              !windows.contains(where: { CFEqual($0, value) }) else { continue }
        windows.append(value as! AXUIElement)
    }
    return listed == nil && windows.isEmpty ? nil : windows
}
func axWindow(_ pid: pid_t, _ windowID: CGWindowID) -> AXUIElement? {
    guard windowID != 0 else { return nil }
    if let known = WindowIndex.shared.element(pid, windowID), axID(known) == windowID { return known }
    guard let match = axWindows(pid)?.first(where: { axID($0) == windowID }) else { return nil }
    AXUIElementSetMessagingTimeout(match, 0.12)
    return match
}

/// AppKit stores document commands under these identifiers in every locale.
/// Only query this on the index worker for an unresolved fullscreen pair.
func axWindowMenu(_ pid: pid_t) -> [(title: String, item: AXUIElement)] {
    func children(_ element: AXUIElement) -> [AXUIElement] {
        AXUIElementSetMessagingTimeout(element, 0.08)
        return axValues(element, [kAXChildrenAttribute])[kAXChildrenAttribute] as? [AXUIElement] ?? []
    }
    guard let bar = axValues(axApp(pid), [kAXMenuBarAttribute])[kAXMenuBarAttribute],
          CFGetTypeID(bar) == AXUIElementGetTypeID(),
          let item = children(bar as! AXUIElement).first(where: {
              axValues($0, [kAXIdentifierAttribute])[kAXIdentifierAttribute] as? String == "com.apple.menu.window"
          }), let menu = children(item).first else { return [] }
    return children(menu).compactMap { command in
        let values = axValues(command, [kAXIdentifierAttribute, kAXTitleAttribute, kAXEnabledAttribute])
        guard values[kAXIdentifierAttribute] as? String == "makeKeyAndOrderFront:",
              values[kAXEnabledAttribute] as? Bool == true,
              let title = values[kAXTitleAttribute] as? String, !title.isEmpty else { return nil }
        return (title, command)
    }
}

// MARK: - Raise a specific window ----------------------------------------------

/// Front-to-back list of normal-layer windows, for the log. An ordering bug is
/// invisible to a "did the target come frontmost?" check — the target lands
/// correctly and some *other* window of the same app rides up with it. Only the
/// full stack shows that.
func zorderSnapshot() -> String {
    guard
        let info = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements],
            kCGNullWindowID) as? [[String: Any]]
    else { return "?" }
    return info.compactMap { d -> String? in
        guard (d[kCGWindowLayer as String] as? Int) == 0,
            let owner = d[kCGWindowOwnerName as String] as? String,
            let wid = d[kCGWindowNumber as String] as? CGWindowID
        else { return nil }
        return "\(owner):\(wid)"
    }.joined(separator: " > ")
}

func raise(_ w: WindowRecord) {
    if w.pid == ProcessInfo.processInfo.processIdentifier, let own = ToolWindowHost.shared.nativeWindow(w.windowID)
    {
        own.deminiaturize(nil)
        own.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        return
    }
    raiseGeneration += 1
    let gen = raiseGeneration
    let t0 = CACurrentMediaTime()
    // windowID 0 is the app-level target used for apps with no windows open
    // (Finder with nothing on screen): there is no window to raise, so
    // activation is the whole job.
    var axMatched = false
    var focusErr: AXError = .success
    if let axWin = axWindow(w.pid, w.windowID) {
        AXUIElementPerformAction(axWin, kAXRaiseAction as CFString)
        // Activating an app orders its *main and key* windows front. Claiming
        // only main leaves key on whichever window the app last used, so that
        // one is brought up too: switch to a reply window and the inbox rides
        // along, landing above the app you switched away from. Claiming both
        // leaves exactly one window for activation to raise.
        _ = AXUIElementSetAttributeValue(axWin, kAXMainAttribute as CFString, kCFBooleanTrue)
        focusErr = AXUIElementSetAttributeValue(axWin, kAXFocusedAttribute as CFString, kCFBooleanTrue)
        axMatched = true
    } else if let command = WindowIndex.shared.menuItem(for: w) {
        // Never press a stale or repurposed menu item.
        let values = axValues(command, [kAXIdentifierAttribute, kAXTitleAttribute])
        if values[kAXIdentifierAttribute] as? String == "makeKeyAndOrderFront:",
           values[kAXTitleAttribute] as? String == w.title {
            focusErr = AXUIElementPerformAction(command, kAXPressAction as CFString)
            axMatched = focusErr == .success
        }
    }
    let axMs = (CACurrentMediaTime() - t0) * 1000
    switcharooLog("raise: z before: \(zorderSnapshot())")
    // Activation is a *request* under macOS 14+ cooperative activation, and it
    // is refused unless we are still the active app. Caught in the wild:
    //   raise: Emacs wid=1540 axMatched=Y activate()=N  → targetIsFrontmost=N
    // The AX raise had already matched the right window; only the app-level
    // activation was denied, so the switch silently did nothing and the user
    // had to invoke switcharoo a second time. commit() now raises before
    // dismissing the panel so we still hold activation when we ask.
    // .activateAllWindows orders *every* window the target owns front, which is
    // the same ordering bug by another route. A window-level pick wants one
    // window raised; only an app-level pick (windowID 0) means "the whole app".
    let target = NSRunningApplication(processIdentifier: w.pid)
    let opts = activationOptions(for: w)
    var activated = target?.activate(options: opts) ?? false
    var retried = false
    if !activated {
        // Asking a second time is the only lever left: .activateIgnoringOtherApps
        // is documented as having no effect since macOS 14, so it is not a
        // stronger form of the same request, just a deprecated spelling of it.
        retried = true
        activated = target?.activate(options: opts) ?? false
    }
    switcharooLog(
        String(
            format: "raise: %@ wid=%u pid=%d axMatched=%@ focus=%@ activate()=%@%@ ax=%.0fms",
            w.appName, w.windowID, w.pid,
            w.windowID == 0 ? "n/a(app-level)" : (axMatched ? "Y" : "**N**"),
            focusErr == .success ? "Y" : "**N**(\(focusErr.rawValue))",
            activated ? "Y" : "**N**",
            retried ? (activated ? " (on retry)" : " (retry also refused)") : "",
            axMs))
    // Both stacks, so a report of "the other window came up too" can be read
    // straight off the log instead of guessed at.

    verifyRaise(w, generation: gen, attemptsLeft: 3)
}

/// A window-level pick raises exactly that window; an app-level pick (the
/// windowID 0 row used for apps with nothing open) means the app itself.
private func activationOptions(for w: WindowRecord) -> NSApplication.ActivationOptions {
    w.windowID == 0 ? [.activateAllWindows] : []
}

/// Bumped on every raise so a pending verification can tell it has been
/// superseded — otherwise a retry could yank the user back to the app they
/// just switched away from.
private var raiseGeneration = 0

/// Activation is a *request*, and macOS refuses it for reasons we have not been
/// able to reproduce on demand (the one captured refusal happened while the
/// target's window was mid-resize). Since the cause is not pinned down, don't
/// trust the return value at all: check whether the target actually came
/// forward and ask again if it did not. Bounded, and
/// abandoned the moment a newer raise supersedes this one, so it can neither
/// spin on an unactivatable app nor fight the user's next switch.
private func verifyRaise(_ w: WindowRecord, generation: Int, attemptsLeft: Int) {
    guard attemptsLeft > 0, generation == raiseGeneration else { return }
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
        guard generation == raiseGeneration else { return }
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier != w.pid else {
            return
        }
        guard let target = NSRunningApplication(processIdentifier: w.pid),
            !target.isTerminated
        else { return }
        switcharooLog(
            "raise: \(w.appName) still not frontmost — asking again (\(attemptsLeft - 1) attempt(s) left)")
        _ = target.activate(options: activationOptions(for: w))
        verifyRaise(w, generation: generation, attemptsLeft: attemptsLeft - 1)
    }
}
