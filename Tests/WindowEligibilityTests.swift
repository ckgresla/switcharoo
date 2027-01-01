import CoreGraphics
import Foundation

@main struct WindowEligibilityTests {
    static func main() {
        func document(_ subrole: String?, _ titled: Bool = false, _ main: Bool = false,
                      _ full: Bool = false, _ controls: Bool = false, role: String = "AXWindow") -> Bool {
            WindowEligibility.document(role: role, subrole: subrole, fullscreen: full, main: main,
                                       hasTitle: titled, hasControls: controls)
        }
        precondition(document("AXStandardWindow", true))
        precondition(document("AXStandardWindow", false, true))
        precondition(document("AXStandardWindow", false, false, false, true))
        precondition(document(nil, false, false, true))
        precondition(!document("AXStandardWindow"))
        precondition(!document("AXFloatingWindow", true))
        precondition(!document("AXDialog", true))
        precondition(!document("AXStandardWindow", true, true, role: "AXScrollArea"))
        precondition(WindowEligibility.keepMissing(fullscreen: true, age: 120))
        precondition(!WindowEligibility.keepMissing(fullscreen: true, age: 601))
        precondition(!WindowEligibility.keepMissing(fullscreen: false, age: 3))
        for (role, main, title, controls, expected) in [
            ("AXDialog", true, true, true, true), ("AXDialog", false, true, true, false),
            ("AXDialog", true, false, true, false), ("AXDialog", true, true, false, false),
            ("AXSystemDialog", true, true, true, false), ("AXFloatingWindow", true, true, true, false)
        ] {
            precondition(WindowEligibility.switchableDialog(
                subrole: role, main: main, hasTitle: title, hasControls: controls) == expected)
        }
        typealias Candidate = WindowEligibility.Candidate
        func candidate(_ id: UInt32, _ size: CGSize, _ title: Bool, _ on: Bool, _ alpha: Double = 1) -> Candidate {
            Candidate(id: id, size: size, alpha: alpha, hasTitle: title, onScreen: on,
                      fillsDisplay: size == CGSize(width: 2560, height: 1440))
        }
        func pick(_ items: [Candidate]) -> UInt32? {
            items.reduce(nil as Candidate?) { prior, next in next.preferred(over: prior) ? next : prior }?.id
        }
        let normal = CGSize(width: 850, height: 520)
        let auxiliary = candidate(1, .init(width: 500, height: 500), false, false)
        let otherSpace = candidate(2, normal, true, false)
        let fullscreen = candidate(3, .init(width: 2560, height: 1440), true, false)
        let visible = candidate(4, normal, true, true)
        precondition(pick([candidate(5, normal, true, true, 0),
                           candidate(6, .init(width: 380, height: 28), true, true)]) == nil)
        precondition(pick([auxiliary, otherSpace]) == 2)
        precondition(pick([otherSpace, auxiliary]) == 2)
        precondition(pick([auxiliary, otherSpace, fullscreen]) == 3)
        precondition(pick([fullscreen, visible, auxiliary]) == 4)
        precondition(pick([auxiliary, candidate(7, normal, false, false)]) == 7)
        // One process, two Spaces. The reader must not suppress its library
        // and the library must not consume the fullscreen candidate.
        precondition(fullscreen.isFullscreenDocument)
        precondition(!visible.isFullscreenDocument)
        precondition(!candidate(8, fullscreen.size, true, false, 0).isFullscreenDocument)
        precondition(visible.allowDesktopFallback(hasDesktop: false, hasFullscreen: true))
        precondition(!auxiliary.allowDesktopFallback(hasDesktop: false, hasFullscreen: true))
        precondition(!visible.allowDesktopFallback(hasDesktop: true, hasFullscreen: true))
        precondition(WindowEligibility.menuTitle(for: "", unresolved: [""], available: ["Reader"]) == "Reader")
        precondition(WindowEligibility.menuTitle(for: "", unresolved: ["", ""], available: ["Reader"]) == nil)
        precondition(WindowEligibility.menuTitle(for: "", unresolved: [""], available: ["A","B"]) == nil)
        precondition(WindowEligibility.menuTitle(for: "A", unresolved: ["A"], available: ["A","A"]) == nil)
        precondition(WindowEligibility.menuTitle(for: "B", unresolved: ["A","B"], available: ["B","A"]) == "B")
        print("Window eligibility passed (main dialogs, fullscreen, other Spaces, auxiliaries, unnamed documents)")
    }
}
