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

extension NSEvent {
    var vimListMove: Int? {
        guard modifierFlags.intersection([.command, .option, .shift, .control]) == .control else { return nil }
        switch charactersIgnoringModifiers?.lowercased() {
        case "j": return 1
        case "k": return -1
        default: return nil
        }
    }
}

final class SteadyCaretEditor: NSTextView {
    override func keyDown(with event: NSEvent) {
        if let direction = event.vimListMove, !hasMarkedText() {
            doCommand(by: direction > 0 ? #selector(NSResponder.moveDown(_:)) : #selector(NSResponder.moveUp(_:)))
            return
        }
        super.keyDown(with: event)
    }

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
    // Keep Quick Switcher's dense release-to-commit geometry independent of search.
    var panelWidth: CGFloat { quickMode ? 700 : SwitcharooSearchMetrics.panelWidth }
    var rowHeight: CGFloat { quickMode ? 36 : 42 }
    var searchHeight: CGFloat { quickMode ? 0 : SwitcharooSearchMetrics.rowHeight }
    private var topInset: CGFloat { quickMode ? 14 : 0 }
    private let bottomInset: CGFloat = 14
    private let appColumnWidth: CGFloat = 138
    private let horizontalPad: CGFloat = 10
    private let iconSize: CGFloat = 20
    private let textFontSize: CGFloat = 14

    var panelSize: CGSize {
        let count = rows.isEmpty && emptyMessage != nil ? 1 : rows.count
        let list = count == 0 ? 0 : topInset + CGFloat(count) * rowHeight + bottomInset
        return CGSize(width: panelWidth, height: searchHeight + list)
    }
    func rowFrame(_ index: Int) -> CGRect {
        CGRect(x: horizontalPad, y: searchHeight + topInset + CGFloat(index) * rowHeight,
               width: bounds.width - horizontalPad * 2, height: rowHeight)
    }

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
        let listY = point.y - searchHeight - topInset
        guard listY >= 0, listY < CGFloat(rows.count) * rowHeight else { return nil }
        let index = Int(listY / rowHeight)
        return rowFrame(index).contains(point) ? index : nil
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
        let cell = CenteredSearchCell(textCell: "")
        cell.blinks = true
        searchField.cell = cell
        searchField.setAccessibilityLabel("Search open windows")
        searchField.isEditable = true
        searchField.isSelectable = true
        searchField.isBordered = false
        searchField.drawsBackground = false
        searchField.focusRingType = .none
        searchField.usesSingleLineMode = true
        searchField.cell?.wraps = false
        searchField.cell?.isScrollable = true
        searchField.font = SwitcharooSearchMetrics.font
        searchField.textColor = .labelColor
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
        searchField.textColor = .labelColor
        searchField.placeholderAttributedString = nil
        searchField.placeholderString = ""
    }

    private func layoutSearchField() {
        guard !quickMode else { return }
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
        if !quickMode {
            drawWindowSearch()
            return
        }
        Theme.bg.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 21, yRadius: 21).fill()
        Theme.line.setStroke()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 20.5, yRadius: 20.5).stroke()
        if let msg = emptyMessage {
            (msg as NSString).draw(at: NSPoint(x: 18, y: 14), withAttributes: [
                .font: SwitcharooTypography.font(size: textFontSize), .foregroundColor: Theme.dim])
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
            let row = rowFrame(i)
            let y = row.minY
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
                icon.draw(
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

extension SwitcherView {
    private static let windowSymbol = NSImage(systemSymbolName: "macwindow", accessibilityDescription: nil)
    private static let headerSymbolSize = NSImage.SymbolConfiguration(pointSize: 18, weight: .regular)

    private func drawWindowSearch() {
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let ink = NSColor(white: dark ? 0.94 : 0.10, alpha: 1)
        let muted = NSColor(white: dark ? 0.68 : 0.42, alpha: 1)
        let radius = Workspace.shared.currentRadius
        NSColor(white: dark ? 0.137 : 1, alpha: 1).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius).fill()
        ink.withAlphaComponent(0.09).setStroke()
        let inset = max(0, radius - 0.5)
        NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: inset, yRadius: inset).stroke()
        let tint = NSImage.SymbolConfiguration(paletteColors: [ink])
        if let glyph = Self.windowSymbol?.withSymbolConfiguration(Self.headerSymbolSize.applying(tint)) {
            let rect = CGRect(x: 34 - glyph.size.width / 2, y: searchHeight / 2 - glyph.size.height / 2,
                              width: glyph.size.width, height: glyph.size.height)
            glyph.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 0.72, respectFlipped: true, hints: nil)
        }
        if let message = emptyMessage {
            (message as NSString).draw(at: NSPoint(x: 24, y: searchHeight + 12),
                                       withAttributes: [.font: NSFont.systemFont(ofSize: 14), .foregroundColor: muted])
            return
        }
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        let secondary = NSMutableParagraphStyle()
        secondary.alignment = .right
        secondary.lineBreakMode = .byTruncatingTail
        let font = NSFont.systemFont(ofSize: 15)
        let small = NSFont.systemFont(ofSize: 13)
        let now = CACurrentMediaTime()
        for (i, item) in rows.enumerated() {
            let row = rowFrame(i)
            let flash = max(0, (rowFlashUntil[item.windowID] ?? 0) - now) / flashDuration
            let alpha = (i == selected ? (dark ? 0.095 : 0.065) : 0) + 0.11 * flash
            if alpha > 0 {
                ink.withAlphaComponent(alpha).setFill()
                NSBezierPath(roundedRect: row.insetBy(dx: 0, dy: 1), xRadius: 11, yRadius: 11).fill()
            }
            let symbol = item.icon ?? Self.windowSymbol
            let icon = item.icon == nil || item.commandID != nil ? symbol?.withSymbolConfiguration(tint) : symbol
            icon?.draw(in: NSRect(x: 23, y: row.midY - 11, width: 22, height: 22), from: .zero,
                       operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            let title = item.title.trimmingCharacters(in: .whitespacesAndNewlines)
            let primary = title.isEmpty ? item.appName : title
            var right = row.maxX - 15
            if primary.caseInsensitiveCompare(item.appName) != .orderedSame {
                let app = highlighted(item.appName, base: [.font: small, .foregroundColor: muted,
                    .paragraphStyle: secondary], match: [.font: NSFont.systemFont(ofSize: 13, weight: .semibold),
                                                         .foregroundColor: ink])
                let width = min(150, ceil(app.size().width) + 2)
                app.draw(in: CGRect(x: right - width, y: row.midY - 8, width: width, height: 18))
                right -= width + 20
            }
            let text = highlighted(primary, base: [.font: font, .foregroundColor: ink, .paragraphStyle: style],
                                   match: [.font: NSFont.systemFont(ofSize: 15, weight: .semibold)])
            let leading = SwitcharooSearchMetrics.leading + 2
            text.draw(in: CGRect(x: leading, y: row.midY - 9, width: max(0, right - leading), height: 20))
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
