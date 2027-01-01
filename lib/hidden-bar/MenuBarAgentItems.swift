//
//  AccessibilityMenuBarInventory.swift
//  Hidden Bar
//
//  Copyright © 2026 Console Labs. All rights reserved.
//

import AppKit
import ApplicationServices

enum AccessibilityMenuBarInventory {
    // Accessibility frames use a top-left origin, AppKit's bottom-left. Only the
    // horizontal position matters for sections, and x is the same in both.
    static func frame(of element: AXUIElement) -> CGRect? {
        var positionValue: CFTypeRef?
        var sizeValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &positionValue) == .success,
              AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &sizeValue) == .success else { return nil }
        var position = CGPoint.zero
        var size = CGSize.zero
        AXValueGetValue(positionValue as! AXValue, .cgPoint, &position)
        AXValueGetValue(sizeValue as! AXValue, .cgSize, &size)
        return CGRect(origin: position, size: size)
    }
}

// The status items MenuBarAgent draws, by owning process. macOS 27 draws every
// app's item itself, in one window per display and Space, and lists them while
// the menu bar is auto-hidden too. Only the apps the held restriction shows
// have an item there: an app it hides has none, also while the bar is on
// screen (measured on 27.2). Frames are Accessibility frames (top-left origin,
// global). A walk takes about 15 ms (ten windows, 110 items, measured).
enum MenuBarAgentItems {
    static let bundleIdentifier = "com.apple.MenuBarAgent"
    // MenuBarAgent can stall while it relays out; every element gets this
    // short timeout instead of the multi-second default.
    static let messagingTimeout: Float = 0.5

    // `owners`: the processes to report, nil for every one. `everyBar` false
    // keeps each owner's items from the first window that lists it, which is
    // enough to know an app has an icon; true keeps one copy per distinct frame
    // (one per display), for drawing over them. Walks Accessibility
    // synchronously: call it off the main thread.
    static func read(owners: Set<pid_t>? = nil, everyBar: Bool = false) -> [pid_t: [CGRect]] {
        guard let agent = NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier).first else { return [:] }
        let app = AXUIElementCreateApplication(agent.processIdentifier)
        AXUIElementSetMessagingTimeout(app, messagingTimeout)
        var found: [pid_t: [CGRect]] = [:]
        for window in children(of: app, attribute: kAXWindowsAttribute) {
            var bar: [pid_t: [CGRect]] = [:]
            for item in children(of: window, attribute: kAXChildrenAttribute) {
                guard let pid = owner(of: item, children: children(of: item, attribute: kAXChildrenAttribute)),
                      owners?.contains(pid) ?? true,
                      everyBar || found[pid] == nil,
                      let frame = AccessibilityMenuBarInventory.frame(of: item),
                      frame.width > 0, frame.height > 0 else { continue }
                bar[pid, default: []].append(frame)
            }
            for (pid, frames) in bar {
                let kept = found[pid] ?? []
                found[pid] = kept + frames.filter { !kept.contains($0) }
            }
            if !everyBar, let owners, owners.isSubset(of: Set(found.keys)) { break }
        }
        return found
    }

    private static func children(of element: AXUIElement, attribute: String) -> [AXUIElement] {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success,
              let children = value as? [AXUIElement] else { return [] }
        children.forEach { AXUIElementSetMessagingTimeout($0, messagingTimeout) }
        return children
    }

    // The app an item belongs to: the process of its first child that is not
    // MenuBarAgent's own. macOS's own extras hold a hosting view of MenuBarAgent
    // and have no owner here. The child's role does not tell: on 27.2.1 it is
    // AXButton (or AXUnknown) in the active display's bar on screen and
    // AXApplication in the others. Reading it would also be a call into every
    // app, and one frozen app would hold up the walk; a process id needs none.
    static func owner(of item: AXUIElement, children: [AXUIElement]) -> pid_t? {
        guard let agent = processIdentifier(of: item) else { return nil }
        return children.lazy.compactMap(processIdentifier(of:)).first { $0 != agent }
    }

    private static func processIdentifier(of element: AXUIElement) -> pid_t? {
        var pid: pid_t = 0
        guard AXUIElementGetPid(element, &pid) == .success, pid > 0 else { return nil }
        return pid
    }
}
