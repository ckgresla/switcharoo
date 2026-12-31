import AppKit

/// Keep the previous clipboard only for the duration of a dictation paste.
/// A later copy by the user always wins. Never write a snapshot to disk.
struct ClipboardSnapshot {
    private let items: [NSPasteboardItem]
    init?(board: NSPasteboard) {
        var copies: [NSPasteboardItem] = []
        for item in board.pasteboardItems ?? [] {
            let copy = NSPasteboardItem()
            for type in item.types {
                if let data = item.data(forType: type) { copy.setData(data, forType: type) }
            }
            guard !copy.types.isEmpty else { return nil }
            copies.append(copy)
        }
        items = copies
    }
    func restore(on board: NSPasteboard, ifUnchanged count: Int) {
        guard board.changeCount == count else { return }
        board.clearContents()
        if !items.isEmpty { board.writeObjects(items) }
    }
}
