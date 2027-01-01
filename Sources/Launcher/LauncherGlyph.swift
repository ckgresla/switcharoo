import SwiftUI

/// SF Symbols share optical sizing and baseline metrics across launcher modes.
struct LauncherGlyph: View {
    let mode: LauncherModel.Intent
    private var symbol: String {
        switch mode {
        case .search: return "magnifyingglass"
        case .calculator: return "plus.forwardslash.minus"
        case .document, .freeText: return "text.alignleft"
        case .web, .google: return "globe"
        }
    }
    var body: some View {
        Image(systemName: symbol).font(.system(size: 21, weight: .regular))
            .symbolRenderingMode(.monochrome).frame(width: 24, height: 24)
    }
}
