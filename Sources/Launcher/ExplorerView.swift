import SwiftUI
import QuickLookThumbnailing
import UniformTypeIdentifiers
import PDFKit

enum ExplorerGeometry {
    static let minimum = CGSize(width: 690, height: 390)
    static func save(_ size: CGSize, key: String) {
        launcherPreferences.defaults.set(NSStringFromSize(size), forKey: key)
    }
    static func frame(in area: CGRect, size: CGSize? = nil, key: String = "explorer.panel") -> CGRect {
        let saved = launcherPreferences.defaults.string(forKey: key).map(NSSizeFromString)
        let target = size ?? saved ?? CGSize(width: min(1360, area.width * 0.78), height: min(930, area.height * 0.78))
        let w = min(max(minimum.width, target.width), max(1, area.width - 32)).rounded()
        let h = min(max(minimum.height, target.height), max(1, area.height - 48)).rounded()
        return CGRect(x: (area.midX - w/2).rounded(), y: (area.midY - h/2).rounded(), width: w, height: h)
    }
}

final class ExplorerWindow: NSWindow {
    weak var session: ExplorerModel?

}

struct ExplorerView: View {
    @ObservedObject var model: ExplorerModel
    let back: (() -> Void)?
    @Environment(\.colorScheme) private var scheme
    @State private var resizeStart: (CGSize, CGPoint)?
    @FocusState private var fieldFocused: Bool
    @FocusState private var renameFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            header.disabled(model.renameTarget != nil)
            GeometryReader { proxy in
                let width = proxy.size.width
                HStack(spacing: 10) {
                    if !model.peek || model.current == nil {
                        if model.layout == .columns && width > 830 && !model.siblings.isEmpty {
                            siblings.disabled(model.renameTarget != nil).frame(width: min(252, width * 0.215))
                        }
                        list.frame(maxWidth: .infinity)
                    }
                    if (model.peek || model.layout == .columns), let item = model.current {
                        ExplorerPreview(item: item, expanded: model.peek)
                            .frame(width: model.peek ? width : width * 0.38)
                            .frame(maxHeight: .infinity)
                            .background(.primary.opacity(0.032), in: RoundedRectangle(cornerRadius: 16))
                            .clipped()
                    }
                }
            }
            footer
        }
        .padding(.horizontal, 14)
        .background(ToolStyle.background(scheme))
        .font(.system(size: 14))
        .foregroundStyle(.primary)
        .buttonStyle(.plain)
        .animation(PanelMotion.current.animation, value: model.layout)
        .animation(PanelMotion.current.animation, value: model.peek)
        .onChange(of: model.renameTarget?.id) { _, id in renameFocused = id != nil }
        .onChange(of: model.filterMode, initial: true) { _, mode in fieldFocused = mode == .editing }
        .onChange(of: fieldFocused) { _, focused in
            if focused && model.filterMode == .results { model.editFilter() }
            if !focused && model.filterMode == .editing { model.filterMode = .results }
        }
    }

    private func icon(_ symbol: String, _ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 16, weight: .medium))
                .frame(width: 34, height: 34).contentShape(Rectangle())
        }.buttonStyle(LauncherHoverStyle(radius: 10)).help(title).accessibilityLabel(title)
    }
    private var header: some View {
        HStack(spacing: 5) {
            if let back { icon("chevron.left", "Back to search · Esc", action: back) }
            if model.filterMode != .closed {
                TextField("Filter names", text: $model.filter).textFieldStyle(.plain)
                    .font(.system(size: 17)).focused($fieldFocused).padding(.leading, 9)
                    .onSubmit { model.submit(finder: false) }
                Button {
                    if model.filterMode == .editing { model.filterMode = .results }
                    else { model.editFilter() }
                } label: {
                    HStack(spacing: 6) {
                        Text(model.filterMode == .editing ? "Results" : "Filter")
                        LauncherKeycap(text: "⇥")
                    }.font(.system(size: 12)).foregroundStyle(.secondary)
                }.fixedSize()
            } else {
                let path = model.ancestors
                if path.count > 3 {
                    Menu {
                        ForEach(path.dropLast(3), id: \.path) { url in
                            Button(url.lastPathComponent) { model.visit(url) }
                        }
                    } label: { Image(systemName: "ellipsis") }.menuStyle(.borderlessButton).frame(width: 32)
                }
                ForEach(path.suffix(3), id: \.path) { url in
                    if url != path.suffix(3).first {
                        Image(systemName: "chevron.right").font(.system(size: 10, weight: .medium)).foregroundStyle(.tertiary)
                    }
                    Button {
                        model.visit(url)
                    } label: {
                        Text(url.path == FileSearchLocations.drive.path ? "iCloud Drive" :
                             url.path == "/" ? "Mac" : url.lastPathComponent)
                            .font(.system(size: 16, weight: url == path.last ? .semibold : .regular))
                            .foregroundStyle(url == path.last ? Color.primary : Color.secondary)
                            .lineLimit(1).truncationMode(.middle)
                    }.buttonStyle(LauncherHoverStyle(horizontal: 6, vertical: 7))
                }
                Spacer(minLength: 0)
            }
            if model.loading { ProgressView().controlSize(.small) }
            icon(model.filterMode == .closed ? "magnifyingglass" : "xmark",
                 model.filterMode == .closed ? "Filter names · /" : "Clear filter") {
                if model.filterMode != .closed { model.clearFilter() } else { model.editFilter() }
            }
            if model.peek {
                icon("arrow.down.right.and.arrow.up.left", "Close preview · Space") { model.peek = false }
            } else {
                icon(model.layout == .columns ? "list.bullet.indent" : "rectangle.split.3x1",
                     model.layout == .columns ? "Show outline · V" : "Show columns · V") { model.toggleLayout() }
            }
            Menu {
                Button("Home") { model.visit(FileManager.default.homeDirectoryForCurrentUser) }
                Button("iCloud Drive") { model.visit(FileSearchLocations.drive) }
                Button("Applications   A") { model.visit(URL(fileURLWithPath: "/Applications", isDirectory: true)) }
                Button("System Applications") { model.visit(URL(fileURLWithPath: "/System/Applications", isDirectory: true)) }
                Button("Downloads") { model.visit(FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads")) }
                Divider()
                Button(model.favorites.contains(model.directory.path) ? "Remove Folder from Favorites   ⌘D" :
                    "Favorite Current Folder   ⌘D") { model.toggleFavorite(model.directory.path) }
                ForEach(model.favorites, id: \.self) { path in
                    Menu(FileSearchLocations.displayPath(path)) {
                        Button("Go to Folder") { model.visit(URL(fileURLWithPath: path, isDirectory: true)) }
                        Button("Remove from Favorites") { model.toggleFavorite(path) }
                    }
                }
                Divider()
                Button("Refresh   ⌘R") { model.refresh() }
                Button(model.hidden ? "Hide Hidden Files" : "Show Hidden Files") { model.toggleHidden() }
                Button("Copy Paths   ⌥⌘C") { model.copyPaths() }
                if !model.marked.isEmpty {
                    Button("Reveal Marked in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting(Array(model.marked))
                        if !model.detached { model.close?() }
                    }
                    Button("Clear Marks") { model.marked.removeAll() }
                }
            } label: { Image(systemName: "ellipsis.circle").font(.system(size: 17)) }
                .menuIndicator(.hidden).menuStyle(.borderlessButton).fixedSize().padding(.horizontal, 5)
                .help("Locations and actions")
            if back != nil {
                icon("arrow.up.forward.square", "Move to new window · ⇧⌘N") { model.detach?() }
            }
        }.padding(.horizontal, 4).frame(height: 68)
    }

    private var siblings: some View {
        ScrollViewReader { reader in
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(model.siblings) { item in
                        let active = item.id == model.directory.path
                        Button { model.visit(item.url) } label: {
                            HStack(spacing: 10) {
                                Image(systemName: "folder").frame(width: 21)
                                Text(item.name).lineLimit(1).truncationMode(.middle)
                                Spacer(minLength: 0)
                            }.padding(.horizontal, 12).frame(height: 38).contentShape(Rectangle())
                                .foregroundStyle(active ? Color.primary : Color.secondary)
                                .background(.primary.opacity(active ? 0.035 : 0), in: RoundedRectangle(cornerRadius: 10))
                        }.buttonStyle(LauncherHoverStyle(radius: 10)).id(item.id)
                    }
                }
            }.onChange(of: model.directory.path, initial: true) { _, id in reader.scrollTo(id) }
        }
    }
    private var list: some View {
        ScrollViewReader { reader in
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(model.rows) { row in
                        fileRow(row).id(row.id)
                            .disabled(model.renameTarget != nil && model.renameTarget?.id != row.id)
                    }
                }
            }
            .onChange(of: model.selection, initial: true) { _, id in if let id { reader.scrollTo(id) } }
            .onChange(of: model.layout) { _, _ in if let id = model.selection { reader.scrollTo(id) } }
            .overlay {
                if model.rows.isEmpty && !model.loading {
                    Text(!model.issue.isEmpty ? model.issue : model.filter.isEmpty ? "Empty folder" : "No matching names")
                        .foregroundStyle(.secondary).multilineTextAlignment(.center).padding()
                }
            }
        }
    }

    private func fileRow(_ row: ExplorerModel.Row) -> some View {
        let item = row.item
        let selected = model.selection == item.id
        let outline = model.layout == .outline
        return HStack(spacing: 9) {
            if outline {
                if item.folder {
                    Button { model.toggleFolder(item) } label: {
                        Image(systemName: model.expanded.contains(item.id) ? "chevron.down" : "chevron.right")
                            .font(.system(size: 11, weight: .medium)).frame(width: 16, height: 28)
                            .contentShape(Rectangle())
                    }.accessibilityLabel("Expand or collapse")
                } else { Color.clear.frame(width: 16) }
            }
            if item.application {
                Image(nsImage: NSWorkspace.shared.icon(forFile: item.id)).resizable().frame(width: 22, height: 22)
            } else {
                Image(systemName: item.folder ? "folder" : "doc").font(.system(size: 16)).frame(width: 22)
                    .foregroundStyle(.secondary)
            }
            if model.renameTarget?.id == item.id {
                TextField("Name", text: $model.proposedName)
                    .textFieldStyle(.plain).focused($renameFocused).disabled(model.renaming)
                    .onSubmit { model.commitRename() }
            } else {
                Text(item.name).fontWeight(selected ? .medium : .regular).lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 2)
            if model.marked.contains(item.url) { Image(systemName: "checkmark.circle.fill") }
            if outline {
                Text(item.label).font(.system(size: 12)).foregroundStyle(.secondary)
                    .frame(width: 100, alignment: .trailing)
                Text(item.modified?.formatted(date: .abbreviated, time: .omitted) ?? "")
                    .font(.system(size: 12)).foregroundStyle(.secondary)
                    .frame(width: 116, alignment: .trailing)
            } else if item.folder {
                Button { model.select(item); model.right() } label: {
                    Image(systemName: "chevron.right").font(.system(size: 11))
                        .frame(width: 22, height: 30).contentShape(Rectangle())
                }.accessibilityLabel("Explore")
            }
        }
        .padding(.leading, CGFloat(min(row.depth, 12)) * 20)
        .padding(.horizontal, 12).frame(height: outline ? 33 : 38)
        .background(.primary.opacity(selected ? 0.075 : 0), in: RoundedRectangle(cornerRadius: 10))
        .contentShape(Rectangle())
        .onTapGesture(count: 2) {
            model.select(item)
            if item.folder { model.right() } else { model.submit(finder: false) }
        }
        .simultaneousGesture(TapGesture().onEnded {
            if model.filterMode == .editing { model.filterMode = .results }
            model.select(item)
        })
        .onDrag { NSItemProvider(object: item.url as NSURL) }
        .contextMenu {
            Button("Open") { model.select(item); model.submit(finder: false) }
            if item.folder { Button("Explore") { model.visit(item.url) } }
            Button("Show in Finder") { model.select(item); model.submit(finder: true) }
            if !item.application { Button("Rename") { model.beginRename(item) } }
            Button("Copy Path") { TextDelivery.copy(item.id) }
            Button(model.marked.contains(item.url) ? "Unmark" : "Mark") { model.select(item); model.toggleMark() }
        }.help(item.id).accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func command(_ title: String, _ key: String, run: @escaping () -> Void) -> some View {
        Button(action: run) { HStack(spacing: 6) { Text(title); LauncherKeycap(text: key) } }
    }
    private var footer: some View {
        HStack(spacing: 15) {
            Text(!model.issue.isEmpty ? model.issue : !model.marked.isEmpty ? "\(model.marked.count) marked" :
                    "\(model.rows.count) " + (model.rows.count == 1 ? "item" : "items"))
                .foregroundStyle(.secondary).lineLimit(1)
            Spacer(minLength: 0)
            if model.renameTarget != nil {
                command("Cancel", "esc") { model.escape() }
                command("Rename", "↩") { model.commitRename() }
            } else if let selected = model.current {
                if !model.peek {
                    command(model.marked.contains(selected.url) ? "Unmark" : "Mark", "M") { model.toggleMark() }
                }
                command(model.peek ? "Close preview" : "Preview", "space") { model.peek.toggle() }
                command("Show in Finder", "⌘ ↩") { model.submit(finder: true) }
                command("Open", "↩") { model.submit(finder: false) }
            }
            if back != nil {
                Image(systemName: "arrow.up.left.and.arrow.down.right").foregroundStyle(.secondary)
                    .frame(width: 21, height: 28).contentShape(Rectangle()).help("Resize Explorer")
                    .gesture(DragGesture(minimumDistance: 1).onChanged { _ in resize(save: false) }
                        .onEnded { _ in resize(save: true) })
            }
        }.font(.system(size: 12)).padding(.horizontal, 9).frame(height: 58)
    }
    private func resize(save: Bool) {
        let controller = LauncherController.shared
        guard let size = controller.panel?.frame.size else { return }
        let mouse = NSEvent.mouseLocation
        let (initial, point) = resizeStart ?? (size, mouse)
        resizeStart = save ? nil : (initial, point)
        controller.resizeExplorer(to: .init(width: initial.width + 2 * (mouse.x - point.x),
                                           height: initial.height - 2 * (mouse.y - point.y)), save: save)
    }
}

private struct ExplorerPreview: View {
    let item: ExplorerItem
    let expanded: Bool
    @State private var ready: String?
    @State private var cloudOnly = false
    @State private var folderItems: [String] = []
    var body: some View {
        VStack(spacing: 14) {
            if item.folder {
                Image(systemName: "folder").font(.system(size: 48, weight: .light)).foregroundStyle(.secondary)
            } else if item.application || cloudOnly {
                Image(nsImage: NSWorkspace.shared.icon(forFile: item.id)).resizable().frame(width: 108, height: 108)
            } else if ready == item.id {
                QuickPreview(url: item.url).id(item.id).frame(maxWidth: .infinity, maxHeight: .infinity)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
            }
            VStack(spacing: 6) {
                Text(item.name).font(.system(size: 16, weight: .semibold)).lineLimit(2).multilineTextAlignment(.center)
                Text(cloudOnly ? "In iCloud · Open to download" : item.application ? item.id : item.label)
                    .font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(2).truncationMode(.middle)
            }
            if item.folder && ready == item.id {
                ForEach(folderItems, id: \.self) { name in
                    Text(name).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
                }
            }
        }
        .padding(expanded ? 24 : 16)
        .task(id: item.id) {
            ready = nil
            cloudOnly = false
            guard !item.application else { return }
            do { try await Task.sleep(for: .milliseconds(115)) } catch { return }
            let entry = item
            let result = await Task.detached(priority: .utility) { () -> (Bool, [String]) in
                let status = try? entry.url.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey])
                if status?.ubiquitousItemDownloadingStatus == .notDownloaded { return (true, []) }
                guard entry.folder, let names = FileManager.default.enumerator(at: entry.url,
                    includingPropertiesForKeys: [], options: [.skipsSubdirectoryDescendants, .skipsHiddenFiles]) else {
                    return (false, [])
                }
                return (false, names.prefix(5).compactMap { ($0 as? URL)?.lastPathComponent })
            }.value
            guard !Task.isCancelled else { return }
            cloudOnly = result.0
            folderItems = result.1
            ready = item.id
        }
    }
}

// QLPreviewView can abort in -deactivate if SwiftUI dismantles it while
// activating. Use immutable, cancellable Quick Look results instead.
enum ExplorerPreviewContent {
    static func excerpt(_ url: URL) -> String? {
        let ext = url.pathExtension.lowercased()
        guard UTType(filenameExtension: ext)?.conforms(to: .plainText) == true ||
                ["md", "org", "csv", "log", "json", "yaml", "toml", "swift", "py", "rs", "js"].contains(ext),
              (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true,
              let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        let limit = 128 * 1024
        guard let data = try? handle.read(upToCount: limit + 1), !data.contains(0) else { return nil }
        return String(decoding: data.prefix(limit), as: UTF8.self) + (data.count > limit ? "\n…" : "")
    }

    static func thumbnail(_ url: URL) async throws -> NSImage {
        let generator = QLThumbnailGenerator.shared
        let request = QLThumbnailGenerator.Request(fileAt: url, size: CGSize(width: 1100, height: 900),
                                                   scale: 1.5, representationTypes: .all)
        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            return try await generator.generateBestRepresentation(for: request).nsImage
        } onCancel: { generator.cancel(request) }
    }
}

private struct QuickPreview: View {
    let url: URL
    @State private var text: String?
    @State private var image: NSImage?
    @State private var pdf: PDFDocument?
    var body: some View {
        Group {
            if let text {
                ScrollView {
                    Text(verbatim: text).font(.system(size: 13, design: .monospaced))
                        .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(15)
                }
            } else if let pdf {
                ExplorerPDF(document: pdf)
            } else if let image {
                Image(nsImage: image).resizable().scaledToFit()
            } else { ProgressView().controlSize(.small) }
        }
        .task(id: url) {
            let source = url
            let content = await Task.detached(priority: .userInitiated) {
                ExplorerPreviewContent.excerpt(source)
            }.value
            guard !Task.isCancelled else { return }
            if let content { text = content; return }
            if source.pathExtension.lowercased() == "pdf" {
                let doc = await Task.detached(priority: .userInitiated) { PDFDocument(url: source) }.value
                guard !Task.isCancelled else { return }
                if let doc { pdf = doc; return }
            }
            let thumbnail = try? await ExplorerPreviewContent.thumbnail(source)
            guard !Task.isCancelled else { return }
            image = thumbnail ?? NSWorkspace.shared.icon(forFile: source.path)
        }
    }
}

private struct ExplorerPDF: NSViewRepresentable {
    let document: PDFDocument
    func makeNSView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.document = document
        return view
    }
    func updateNSView(_ view: PDFView, context: Context) {}
}
