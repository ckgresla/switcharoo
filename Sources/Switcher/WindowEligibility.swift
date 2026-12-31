import Foundation

/// "Main windows" means independently switchable document windows, not just
/// the one AXMain window an app currently focuses.
enum WindowEligibility {
    static func document(role: String?, subrole: String?, fullscreen: Bool, main: Bool,
                         hasTitle: Bool, hasControls: Bool) -> Bool {
        guard role == "AXWindow" else { return false }
        if fullscreen { return true }
        guard subrole == "AXStandardWindow" || subrole == nil || subrole == "AXUnknown" else { return false }
        return main || hasControls || (hasTitle && subrole == "AXStandardWindow")
    }
    static func unconfirmed(size: CGSize, alpha: Double, hasTitle: Bool, hasDocuments: Bool,
                            fresh: Bool, onScreen: Bool) -> Bool {
        guard size.width >= 100, size.height >= 60, alpha > 0 else { return false }
        // Untitled layer-zero backing surfaces (child frames, tooltips and
        // previews) coexist with the real application window in Core Graphics.
        if hasDocuments && !hasTitle { return false }
        return !fresh || (onScreen && hasTitle)
    }
    static func keepMissing(fullscreen: Bool, age: TimeInterval) -> Bool {
        // The other Space's WindowServer list may omit a fullscreen document
        // indefinitely. Retain its last AX identity until a replacement arrives.
        age < (fullscreen ? 600 : 2)
    }
}
