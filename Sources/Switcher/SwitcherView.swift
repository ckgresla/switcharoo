import AppKit
import ApplicationServices
import Carbon.HIToolbox
import ServiceManagement

// MARK: - Theme ----------------------------------------------------------------
// Approved neutral switcher surfaces and selection colors.
enum Theme {
    static var isDark: Bool {
        NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    }
    private static func gray(_ light: CGFloat, _ dark: CGFloat) -> NSColor {
        NSColor(white: (isDark ? dark : light) / 255, alpha: 1)
    }
    static var bg: NSColor { gray(255, 35) }
    static var fg: NSColor { gray(35, 237) }
    static var dim: NSColor { gray(104, 171) }
    static var line: NSColor { gray(228, 60) }
    static var sel: NSColor { gray(237, 56) }
}

// MARK: - Search field ---------------------------------------------------------
// NSTextField subclass that tints the native caret to the theme foreground.
class PersistentSearchCell: NSTextFieldCell {
    var blinks = false
    private lazy var editor: NSTextView = {
        let editor = SteadyCaretEditor()
        editor.blinks = blinks
        editor.isFieldEditor = true
        editor.textContainer?.lineFragmentPadding = 0
        return editor
    }()
    override func fieldEditor(for controlView: NSView) -> NSTextView? { editor }
}
/// NSTextField otherwise draws its text at the top of our 30-point input slot,
/// while its field editor uses another vertical origin for the caret.
class CenteredSearchCell: PersistentSearchCell {
    override func drawingRect(forBounds rect: NSRect) -> NSRect {
        var result = super.drawingRect(forBounds: rect)
        result.origin.x = rect.origin.x
        result.size.width = rect.width
        let height = min(result.height, cellSize(forBounds: rect).height)
        result.origin.y += (result.height - height) / 2
        result.size.height = height
        return result
    }
    override func select(
        withFrame rect: NSRect, in view: NSView, editor: NSText, delegate: Any?, start: Int, length: Int
    ) {
        super.select(
            withFrame: drawingRect(forBounds: rect), in: view, editor: editor, delegate: delegate, start: start,
            length: length)
    }
    override func edit(withFrame rect: NSRect, in view: NSView, editor: NSText, delegate: Any?, event: NSEvent?) {
        super.edit(
            withFrame: drawingRect(forBounds: rect), in: view, editor: editor, delegate: delegate, event: event)
    }
}

final class SteadyCaretEditor: NSTextView {
    var blinks = false
    override func drawInsertionPoint(in rect: NSRect, color: NSColor, turnedOn flag: Bool) {
        super.drawInsertionPoint(in: rect, color: color, turnedOn: blinks ? flag : true)
    }
}
final class SearchField: NSTextField {
    override var alignmentRectInsets: NSEdgeInsets { NSEdgeInsetsZero }
    override func becomeFirstResponder() -> Bool {
        let ok = super.becomeFirstResponder()
        if ok { refreshEditorColors() }
        return ok
    }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshEditorColors()
    }
    private func refreshEditorColors() {
        guard let editor = currentEditor() as? NSTextView else { return }
        // Resolve against this field's window, including per-window appearances.
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let color = NSColor.labelColor.usingColorSpace(.deviceRGB) ?? .labelColor
            editor.insertionPointColor = color
            editor.selectedTextAttributes = [.backgroundColor: color.withAlphaComponent(0.18)]
        }
        editor.needsDisplay = true
    }
}

// MARK: - Switcher UI ----------------------------------------------------------
final class SwitcherView: NSView {
    // Layout constants — change here to scale the whole UI. A future version
    // will read these from a config file.
    let panelWidth = SwitcharooSearchMetrics.panelWidth
    let rowHeight: CGFloat = 36
    let pad: CGFloat = 14
    private let baseSearchHeight = SwitcharooSearchMetrics.rowHeight
    /// Effective search-bar height. In quick mode the search bar is hidden
    /// entirely so the panel collapses up against the rows.
    var searchHeight: CGFloat { quickMode ? 0 : baseSearchHeight }
    let appColumnWidth: CGFloat = 138
    let horizontalPad: CGFloat = 10
    let iconSize: CGFloat = 20
    let textFontSize: CGFloat = 14
    let searchFontSize = SwitcharooSearchMetrics.fontSize

    var rows: [WindowRecord] = []
    var selected: Int = 0
    var query: String = ""
    var axTrusted: Bool = true
    /// Per-windowID flash deadlines (mach time). While in window, a highlight
    /// fades over the row to signal "this row just updated".
    var rowFlashUntil: [CGWindowID: TimeInterval] = [:]
    let flashDuration: TimeInterval = 0.35
    var quickMode: Bool = false {
        didSet {
            searchField.isHidden = quickMode
            needsLayout = true
            needsDisplay = true
        }
    }

    var queryIsEmpty: Bool { query.isEmpty }

    let searchField = SearchField()

    override init(frame: NSRect) {
        super.init(frame: frame)
        configureSearchField()
        // .inVisibleRect auto-resizes the tracking area with the view, so
        // we don't have to update it on each panel resize.
        let area = NSTrackingArea(
            rect: .zero,
            options: [.activeAlways, .mouseMoved, .inVisibleRect],
            owner: self, userInfo: nil)
        addTrackingArea(area)
    }
    required init?(coder: NSCoder) { fatalError("unsupported") }

    override var isFlipped: Bool { true }

    /// Returns the row index under a local point, or nil if the point is over
    /// the search bar / outside the list.
    func rowIndex(at point: NSPoint) -> Int? {
        guard !rows.isEmpty, point.y >= searchHeight + pad else { return nil }
        let listY = point.y - (searchHeight + pad)
        let i = Int(listY / rowHeight)
        return (i >= 0 && i < rows.count) ? i : nil
    }

    override func mouseMoved(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        guard let i = rowIndex(at: p), i != selected else { return }
        (NSApp.delegate as? App)?.setSelected(i)
    }

    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        guard let i = rowIndex(at: p) else { return }
        (NSApp.delegate as? App)?.commit(atRow: i)
    }

    private func configureSearchField() {
        searchField.cell = CenteredSearchCell(textCell: "")
        searchField.isEditable = true
        searchField.isSelectable = true
        searchField.isBordered = false
        searchField.drawsBackground = false
        searchField.focusRingType = .none
        searchField.usesSingleLineMode = true
        searchField.cell?.wraps = false
        searchField.cell?.isScrollable = true
        searchField.font = SwitcharooSearchMetrics.font
        searchField.textColor = Theme.fg
        searchField.alignment = .left
        refreshThemeColors()
        addSubview(searchField)
        layoutSearchField()
    }

    /// Re-resolve theme-dependent colors on the search field. These are baked
    /// into attributed strings / properties rather than being dynamic NSColors,
    /// so a system appearance switch after launch would otherwise leave e.g.
    /// a light-gray placeholder invisible on the dark panel. Called on every
    /// show().
    func refreshThemeColors() {
        searchField.textColor = Theme.fg
        searchField.placeholderAttributedString = nil
        searchField.placeholderString = ""
    }

    private func layoutSearchField() {
        let h = SwitcharooSearchMetrics.fieldHeight
        searchField.frame = NSRect(
            x: SwitcharooSearchMetrics.leading,
            y: (searchHeight - h) / 2,
            width: bounds.width - SwitcharooSearchMetrics.leading - SwitcharooSearchMetrics.trailing,
            height: h)
    }

    override func layout() {
        super.layout()
        layoutSearchField()
    }

    /// Empty-state message to render when there are no rows.
    /// Returns nil when the user is actively searching (we stay silent on
    /// no-match), which collapses the panel to just the search bar.
    var emptyMessage: String? {
        guard rows.isEmpty else { return nil }
        if !queryIsEmpty { return nil }
        if !axTrusted {
            return "Grant Accessibility in System Settings → Privacy & Security → Accessibility"
        }
        return "No windows"
    }

    /// Build an attributed string for `haystack`, with substrings matching
    /// `query` (case-insensitive) styled with `match` instead of `base`.
    private func highlighted(
        _ haystack: String,
        base: [NSAttributedString.Key: Any],
        match: [NSAttributedString.Key: Any]
    ) -> NSAttributedString {
        let attr = NSMutableAttributedString(string: haystack, attributes: base)
        guard !query.isEmpty else { return attr }
        let nsH = haystack as NSString
        var searchRange = NSRange(location: 0, length: nsH.length)
        while searchRange.length > 0 {
            let found = nsH.range(of: query, options: .caseInsensitive, range: searchRange)
            if found.location == NSNotFound { break }
            attr.addAttributes(match, range: found)
            let nextStart = found.location + found.length
            searchRange = NSRange(location: nextStart, length: nsH.length - nextStart)
        }
        return attr
    }

    override func draw(_ dirtyRect: NSRect) {
        Theme.bg.setFill()
        let path = NSBezierPath(roundedRect: bounds, xRadius: 21, yRadius: 21)
        path.fill()
        Theme.line.setStroke()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 20.5, yRadius: 20.5).stroke()

        // If the panel collapsed to just the search bar, don't draw a divider
        // or any list area.
        let hasContent = !rows.isEmpty || emptyMessage != nil
        guard hasContent else { return }

        // Divider between search bar and rows. In quick mode the search bar
        // is hidden (searchHeight == 0) so there's nothing to divide.
        if searchHeight > 0 {
            Theme.line.setFill()
            NSRect(x: 0, y: searchHeight, width: bounds.width, height: 1).fill()
        }

        if rows.isEmpty, let msg = emptyMessage {
            let emptyAttrs: [NSAttributedString.Key: Any] = [
                .font: SwitcharooTypography.font(size: textFontSize),
                .foregroundColor: Theme.dim,
            ]
            (msg as NSString).draw(
                at: NSPoint(x: pad + 4, y: searchHeight + 14),
                withAttributes: emptyAttrs)
            return
        }

        // Layout: [right-aligned app name | icon | left-aligned title]
        let appColRight = horizontalPad + 16 + appColumnWidth
        let iconX = appColRight + 14
        let titleX = iconX + iconSize + 14
        let lineHeight = NSAttributedString(
            string: "Ag", attributes: [.font: SwitcharooTypography.font(size: textFontSize)]
        ).size().height
        let textY = (rowHeight - lineHeight) / 2

        // Regular Inter; app names are secondary unless selected. Matches underline.
        let nameParaStyle = NSMutableParagraphStyle()
        nameParaStyle.alignment = .right
        nameParaStyle.lineBreakMode = .byTruncatingTail

        let titleParaStyle = NSMutableParagraphStyle()
        titleParaStyle.alignment = .left
        titleParaStyle.lineBreakMode = .byTruncatingTail

        let nameBase: [NSAttributedString.Key: Any] = [
            .font: SwitcharooTypography.font(size: textFontSize),
            .foregroundColor: Theme.fg,
            .paragraphStyle: nameParaStyle,
        ]
        let nameMatch: [NSAttributedString.Key: Any] = [
            .underlineStyle: NSUnderlineStyle.single.rawValue,
            .underlineColor: Theme.fg.withAlphaComponent(0.5),
        ]
        let titleBase: [NSAttributedString.Key: Any] = [
            .font: SwitcharooTypography.font(size: textFontSize),
            .foregroundColor: Theme.fg,
            .paragraphStyle: titleParaStyle,
        ]
        let titleMatch: [NSAttributedString.Key: Any] = [
            .underlineStyle: NSUnderlineStyle.single.rawValue,
            .underlineColor: Theme.fg.withAlphaComponent(0.5),
        ]

        // Right padding inside each row (mirrors the pad + 12 on the left of
        // the app column, so left/right gutters look equal).
        let rightInset: CGFloat = 16

        let now = CACurrentMediaTime()
        for (i, r) in rows.enumerated() {
            let y = searchHeight + pad + CGFloat(i) * rowHeight
            let row = NSRect(x: horizontalPad, y: y, width: bounds.width - 2 * horizontalPad, height: rowHeight)
            if i == selected {
                Theme.sel.setFill()
                NSBezierPath(
                    roundedRect: row,
                    xRadius: 10, yRadius: 10
                ).fill()
            }
            // Zlip flash on live title change. Alpha eases from ~0.18 → 0.
            if let until = rowFlashUntil[r.windowID], until > now {
                let remaining = until - now
                let alpha = 0.18 * (remaining / flashDuration)
                Theme.fg.withAlphaComponent(alpha).setFill()
                NSBezierPath(
                    roundedRect: row,
                    xRadius: 10, yRadius: 10
                ).fill()
            }
            // App name — right-aligned in its column, ellipsis-truncated if
            // longer than the column.
            var rowNameBase = nameBase
            rowNameBase[.foregroundColor] = i == selected ? Theme.fg : Theme.dim
            let nameAttr = highlighted(r.appName, base: rowNameBase, match: nameMatch)
            let nameRect = NSRect(
                x: horizontalPad + 16, y: y + textY,
                width: appColumnWidth, height: lineHeight)
            nameAttr.draw(in: nameRect)

            // Icon
            if let icon = r.icon {
                let iconRect = NSRect(
                    x: iconX,
                    y: y + (rowHeight - iconSize) / 2,
                    width: iconSize, height: iconSize)
                MonochromeIcon.render(icon).draw(
                    in: iconRect, from: .zero, operation: .sourceOver,
                    fraction: 1.0, respectFlipped: true, hints: nil)
            }

            // Title — ellipsis-truncated to stay inside the right gutter.
            let titleAttr = highlighted(r.title, base: titleBase, match: titleMatch)
            let titleRect = NSRect(
                x: titleX, y: y + textY,
                width: row.maxX - rightInset - titleX, height: lineHeight)
            titleAttr.draw(in: titleRect)
        }
    }
}

final class SwitcherPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    /// When the panel is key, intercept the management shortcuts directly
    /// (Cmd+M / Cmd+H / Cmd+Q / Cmd+Opt+Q) and dispatch to App. Both NSWindow
    /// defaults (miniaturize) and NSApplication defaults (Hide Application)
    /// can otherwise swallow these before our main-menu items see them.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if let recorder = firstResponder as? WMRecorderButton, recorder.recording {
            recorder.keyDown(with: event)
            return true
        }
        if AppShortcuts.shared.matches(.settings, event: event) {
            (NSApp.delegate as? App)?.openPrefs(nil)
            return true
        }
        let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard let app = NSApp.delegate as? App else {
            return super.performKeyEquivalent(with: event)
        }
        let chars = event.charactersIgnoringModifiers?.lowercased() ?? ""
        if mods == [.command, .option], chars == "q" {
            app.forceQuitHighlighted(nil)
            return true
        }
        if mods == .command {
            switch chars {
            case "m":
                app.minimizeHighlighted(nil)
                return true
            case "h":
                app.hideHighlighted(nil)
                return true
            case "q":
                app.handleQuit(nil)
                return true
            default: break
            }
        }
        return super.performKeyEquivalent(with: event)
    }

    /// In quick mode there's no NSTextField first responder, so arrow keys,
    /// Tab, Esc, and Enter come straight to the panel's keyDown.
    override func keyDown(with event: NSEvent) {
        if let app = NSApp.delegate as? App, app.quickMode {
            switch Int(event.keyCode) {
            case kVK_DownArrow:
                app.cycle(reverse: false)
                return
            case kVK_UpArrow:
                app.cycle(reverse: true)
                return
            case kVK_Tab:
                app.cycle(reverse: event.modifierFlags.contains(.shift))
                return
            case kVK_Escape:
                app.cancel()
                return
            case kVK_Return, kVK_ANSI_KeypadEnter:
                app.commit()
                return
            default:
                break
            }
        }
        super.keyDown(with: event)
    }
}
