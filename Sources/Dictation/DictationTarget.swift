import AppKit
import ApplicationServices

/// The actual field focused when dictation began. Never infer a destination
/// from the last active app, a selection, or the availability of Edit > Paste.
struct DictationTarget: Equatable {
    let pid: pid_t
    let field: AXUIElement

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.pid == rhs.pid && CFEqual(lhs.field, rhs.field)
    }

    static func allowsApp(_ bundle: String?) -> Bool {
        guard let bundle, !bundle.isEmpty else { return false }
        return bundle != "com.apple.finder" && bundle != "com.apple.dock"
            && bundle != "com.apple.loginwindow"
    }

    static func accepts(_ attributes: [String: AnyObject], writable: (String) -> Bool) -> Bool {
        guard attributes[kAXEnabledAttribute] as? Bool != false,
              attributes[kAXFocusedAttribute] as? Bool != false,
              attributes[kAXSubroleAttribute] as? String != kAXSecureTextFieldSubrole,
              let role = attributes[kAXRoleAttribute] as? String else { return false }
        let editable = attributes["AXIsEditable"] as? Bool ?? attributes["AXEditable"] as? Bool
        guard editable != false else { return false }
        switch role {
        case kAXTextFieldRole, kAXTextAreaRole, "AXSearchField":
            return editable == true || writable(kAXSelectedTextAttribute) || writable(kAXValueAttribute)
        case kAXComboBoxRole, kAXGroupRole, "AXWebArea":
            // Some web editors expose an editable group. A generic focusable
            // region, selectable text or a writable selection range is insufficient.
            return editable == true || writable(kAXSelectedTextAttribute)
        default: return false
        }
    }

    static func capture() -> Self? {
        guard let app = NSWorkspace.shared.frontmostApplication, app.activationPolicy == .regular,
              app.processIdentifier != ProcessInfo.processInfo.processIdentifier,
              allowsApp(app.bundleIdentifier), AXIsProcessTrusted() else { return nil }
        let pid = app.processIdentifier
        let application = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(application, 0.035)
        var raw: CFTypeRef?
        guard AXUIElementCopyAttributeValue(application, kAXFocusedUIElementAttribute as CFString, &raw) == .success,
              let raw, CFGetTypeID(raw) == AXUIElementGetTypeID() else { return nil }
        let field = raw as! AXUIElement
        AXUIElementSetMessagingTimeout(field, 0.035)
        var owner: pid_t = 0
        guard AXUIElementGetPid(field, &owner) == .success, owner == pid else { return nil }
        // Check editability without fetching the value or selected text.
        let attributes = axValues(field, [kAXRoleAttribute, kAXSubroleAttribute, kAXEnabledAttribute,
                                          kAXFocusedAttribute, "AXIsEditable", "AXEditable"])
        let accepted = accepts(attributes) { key in
            var flag = DarwinBoolean(false)
            return AXUIElementIsAttributeSettable(field, key as CFString, &flag) == .success && flag.boolValue
        }
        guard accepted, NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { return nil }
        return Self(pid: pid, field: field)
    }
}
