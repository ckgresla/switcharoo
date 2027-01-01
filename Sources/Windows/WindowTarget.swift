import AppKit
import ApplicationServices

/// A move stays bound to the process captured at key-down. A switcher selection
/// or saved layout additionally requires the exact WindowServer ID.
struct WindowTarget {
    let element: AXUIElement
    let values: [String: AnyObject]

    enum Issue: Error {
        case disabled, busy, unavailable, missingSelection, ambiguous, dialog

        func message(app: String) -> String {
            switch self {
            case .disabled: return "Reopen \(app) to restore window access"
            case .busy: return "\(app) is busy. Try again shortly."
            case .unavailable: return "Focus a window in \(app) and try again"
            case .missingSelection: return "Select that window again"
            case .ambiguous: return "Choose a window in \(app)"
            case .dialog: return "Close the dialog in \(app) first"
            }
        }
    }

    static func resolve(_ target: WMTarget) throws -> WindowTarget {
        let app = AXUIElementCreateApplication(target.pid)
        AXUIElementSetMessagingTimeout(app, 0.2)
        let explicit = target.windowID.flatMap { $0 == 0 ? nil : $0 }
        var busy = false

        func read(_ item: AXUIElement, _ key: String) throws -> CFTypeRef? {
            var result: CFTypeRef?
            switch AXUIElementCopyAttributeValue(item, key as CFString, &result) {
            case .success: return result
            case .apiDisabled: throw Issue.disabled
            case .cannotComplete: busy = true
            default: break
            }
            return nil
        }

        func element(_ object: CFTypeRef?) -> AXUIElement? {
            guard let object, CFGetTypeID(object) == AXUIElementGetTypeID() else { return nil }
            let item = object as! AXUIElement
            var pid: pid_t = 0
            guard AXUIElementGetPid(item, &pid) == .success, pid == target.pid else { return nil }
            AXUIElementSetMessagingTimeout(item, 0.2)
            return item
        }

        func inspect(_ window: AXUIElement?, focused: Bool = false) throws -> WindowTarget? {
            guard let window else { return nil }
            if let explicit, axID(window) != explicit { return nil }
            let keys = [kAXRoleAttribute, kAXSubroleAttribute, "AXFullScreen", kAXPositionAttribute,
                        kAXSizeAttribute, kAXMinimizedAttribute, kAXMainAttribute, kAXFocusedAttribute]
            var values = axValues(window, keys)
            // Some apps omit required keys from an otherwise successful batch.
            if values[kAXRoleAttribute] == nil {
                values[kAXRoleAttribute] = try read(window, kAXRoleAttribute)
                if values[kAXRoleAttribute] != nil {
                    for key in [kAXSubroleAttribute, "AXFullScreen", kAXMinimizedAttribute] where values[key] == nil {
                        values[key] = try read(window, key)
                    }
                }
            }
            let role = values[kAXRoleAttribute] as? String
            let subrole = values[kAXSubroleAttribute] as? String
            if role == kAXSheetRole || subrole == kAXSystemDialogSubrole {
                if focused { throw Issue.dialog }
                return nil
            }
            guard role == kAXWindowRole, values[kAXMinimizedAttribute] as? Bool != true,
                  subrole != kAXFloatingWindowSubrole || explicit != nil else { return nil }
            for key in [kAXPositionAttribute, kAXSizeAttribute] where values[key] == nil {
                values[key] = try read(window, key)
            }
            guard values[kAXPositionAttribute] != nil, values[kAXSizeAttribute] != nil else { return nil }
            return WindowTarget(element: window, values: values)
        }

        // The normal shortcut path needs one focus lookup and one attribute batch.
        // Retry a transient miss before considering any other frame.
        for attempt in 0...1 {
            busy = false
            if let result = try inspect(element(read(app, kAXFocusedWindowAttribute)), focused: true) {
                return result
            }
            if explicit != nil { break }
            if let control = try element(read(app, kAXFocusedUIElementAttribute)),
               let result = try inspect(element(read(control, kAXWindowAttribute)), focused: true) {
                return result
            }
            if attempt == 0 { Thread.sleep(forTimeInterval: 0.018) }
        }
        if busy && explicit == nil { throw Issue.busy }
        if let result = try inspect(element(read(app, kAXMainWindowAttribute)), focused: true) {
            return result
        }
        let windows = try read(app, kAXWindowsAttribute) as? [AXUIElement] ?? []
        var candidates = [WindowTarget]()
        for window in windows {
            guard let result = try inspect(element(window)) else { continue }
            if explicit != nil { return result }
            let values = result.values
            guard WindowEligibility.document(
                role: values[kAXRoleAttribute] as? String, subrole: values[kAXSubroleAttribute] as? String,
                fullscreen: values["AXFullScreen"] as? Bool ?? false, main: values[kAXMainAttribute] as? Bool ?? false,
                hasTitle: (try read(window, kAXTitleAttribute) as? String)?.isEmpty == false,
                hasControls: try read(window, kAXCloseButtonAttribute) != nil)
            else { continue }
            candidates.append(result)
        }
        if explicit != nil { throw busy ? Issue.busy : Issue.missingSelection }
        if let choice = preferred(candidates.map { ($0.values[kAXFocusedAttribute] as? Bool == true,
                                                    $0.values[kAXMainAttribute] as? Bool == true) }) {
            return candidates[choice]
        }
        if busy { throw Issue.busy }
        throw candidates.isEmpty ? Issue.unavailable : Issue.ambiguous
    }

    static func preferred(_ flags: [(focused: Bool, main: Bool)]) -> Int? {
        let focused = flags.indices.filter { flags[$0].focused }
        if !focused.isEmpty { return focused.count == 1 ? focused.first : nil }
        let main = flags.indices.filter { flags[$0].main }
        if main.count == 1 { return main.first }
        return flags.count == 1 ? 0 : nil
    }
}
