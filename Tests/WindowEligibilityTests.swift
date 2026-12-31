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
        let normal = CGSize(width: 850, height: 520)
        func cg(_ size: CGSize, _ alpha: Double, _ title: Bool, _ docs: Bool, _ fresh: Bool, _ on: Bool) -> Bool {
            WindowEligibility.unconfirmed(size: size, alpha: alpha, hasTitle: title,
                hasDocuments: docs, fresh: fresh, onScreen: on)
        }
        precondition(!cg(normal, 0, true, true, false, true))
        precondition(!cg(.init(width: 380, height: 28), 1, true, false, false, true))
        precondition(!cg(normal, 1, false, true, false, true))
        precondition(cg(normal, 1, true, true, true, true))
        precondition(cg(normal, 1, false, false, false, false))
        print("Window eligibility passed (full screen, auxiliaries, unnamed documents, fallback)")
    }
}
