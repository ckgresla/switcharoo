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
    // AX may only expose a dialog (including the main window in some
    // browsers), while WindowServer also lists shadows and backing surfaces.
    // Keep fullscreen documents separate from the provisional desktop target.
    struct Candidate {
        let id: UInt32
        let size: CGSize
        let alpha: Double
        let hasTitle: Bool
        let onScreen: Bool
        let fillsDisplay: Bool

        var eligible: Bool {
            size.width >= 100 && size.height >= 60 && alpha > 0
                && size.width.isFinite && size.height.isFinite
        }

        var isFullscreenDocument: Bool { eligible && fillsDisplay && hasTitle }

        func allowDesktopFallback(hasDesktop: Bool, hasFullscreen: Bool) -> Bool {
            eligible && !hasDesktop && (!hasFullscreen || hasTitle)
        }

        func preferred(over prior: Candidate?) -> Bool {
            guard eligible else { return false }
            guard let prior else { return true }
            if hasTitle != prior.hasTitle { return hasTitle }
            if onScreen != prior.onScreen { return onScreen }
            if fillsDisplay != prior.fillsDisplay { return fillsDisplay }
            // Preserve WindowServer order for equally credible candidates.
            return !hasTitle && size.width * size.height > prior.size.width * prior.size.height
        }
    }

    static func menuTitle(for title: String, unresolved: [String], available: [String]) -> String? {
        // WindowServer can withhold names. Infer only a single unmatched pair.
        if title.isEmpty { return unresolved.count == 1 && available.count == 1 ? available.first : nil }
        guard unresolved.filter({ $0 == title }).count == 1,
              available.filter({ $0 == title }).count == 1 else { return nil }
        return title
    }

    static func switchableDialog(subrole: String?, main: Bool, hasTitle: Bool, hasControls: Bool) -> Bool {
        subrole == "AXDialog" && main && hasTitle && hasControls
    }

    static func keepMissing(fullscreen: Bool, age: TimeInterval) -> Bool {
        // The other Space's WindowServer list may omit a fullscreen document
        // indefinitely. Retain its last AX identity until a replacement arrives.
        age < (fullscreen ? 600 : 2)
    }
}
