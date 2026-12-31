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

/// One AX query for an app's windows, shared by every AX path in this file.
/// Telling "AX told us nothing" apart from "AX told us there is nothing" is the
/// whole game here — the first means fall back to what we knew last time, the
/// second means the app really has no windows — so the result says which.
struct AXWindowQuery {
    /// nil when AX gave no usable answer: an error, a timeout, or the empty
    /// list Chromium-backed apps return once their windows are on another
    /// Space. Non-nil — *including empty* — means AX answered authoritatively.
    var windows: [(element: AXUIElement, windowID: CGWindowID)]?
    /// AX listed real windows we could not map to a CGWindowID, so we are blind
    /// for this app even though it answered.
    var hadUnresolvable = false
    var error: AXError = .success
}

func axQueryWindows(_ pid: pid_t) -> AXWindowQuery {
    guard let axGet = axGetWindow else { return AXWindowQuery(windows: nil) }
    var raw: AnyObject?
    let err = AXUIElementCopyAttributeValue(
        axApp(pid), kAXWindowsAttribute as CFString, &raw)
    guard err == .success, let elems = raw as? [AXUIElement], !elems.isEmpty else {
        return AXWindowQuery(windows: nil, error: err)
    }
    var out: [(element: AXUIElement, windowID: CGWindowID)] = []
    var unresolvable = false
    for e in elems {
        // Finder reports the *desktop* here as an AXScrollArea: not a window,
        // and it has no CGWindowID. Match on role, not subrole — a browser
        // window can legitimately be subrole AXDialog.
        var roleRaw: AnyObject?
        guard AXUIElementCopyAttributeValue(e, kAXRoleAttribute as CFString, &roleRaw) == .success,
            (roleRaw as? String) == kAXWindowRole
        else { continue }
        var wid: CGWindowID = 0
        if axGet(e, &wid) == .success { out.append((e, wid)) } else { unresolvable = true }
    }
    return AXWindowQuery(windows: out, hadUnresolvable: unresolvable, error: err)
}

/// The AX element for one specific window, or nil if AX cannot see it.
/// windowID 0 is the app-level sentinel and never matches a window.
func axWindow(_ pid: pid_t, _ windowID: CGWindowID) -> AXUIElement? {
    guard windowID != 0 else { return nil }
    return axQueryWindows(pid).windows?.first { $0.windowID == windowID }?.element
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
    }
    let axMs = (CACurrentMediaTime() - t0) * 1000
    let zBefore = zorderSnapshot()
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
    switcharooLog("raise: z before: \(zBefore)")
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
        switcharooLog("raise: z after : \(zorderSnapshot())")
    }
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
