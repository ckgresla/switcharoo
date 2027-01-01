import Foundation
import CoreServices
import NaturalLanguage

enum FileSearchLocations {
    static let drive = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs", isDirectory: true)

    static var protectedFolders: [URL] {
        let local: [FileManager.SearchPathDirectory] = [.desktopDirectory, .documentDirectory, .downloadsDirectory]
        return [drive] + local.compactMap { FileManager.default.urls(for: $0, in: .userDomainMask).first }
    }

    // Spotlight silently omits protected folders from a home-wide query.
    // Opening just the directory lets macOS ask for access without reading files.
    static func requestAccess(to directory: URL) -> Bool {
        guard let handle = opendir(directory.path) else { return false }
        closedir(handle)
        return true
    }

    static func displayPath(_ parent: String) -> String {
        let path = drive.path
        if parent == path { return "iCloud Drive" }
        if parent.hasPrefix(path + "/") { return "iCloud Drive" + parent.dropFirst(path.count) }
        return (parent as NSString).abbreviatingWithTildeInPath
    }
}

struct SearchHit: Identifiable, Equatable {
    enum Kind: String { case name = "", recent = "Recent", content = "Contents", related = "Related", snippet = "Snippet" }
    let id: String
    let title: String
    let detail: String
    let symbol: String
    let kind: Kind
    private(set) var isFolder = false
    var url: URL?
    var snippet: UUID?

    init(file: URL, kind: Kind, folder: Bool = false) {
        id = file.path
        url = file
        title = file.lastPathComponent
        detail = FileSearchLocations.displayPath(file.deletingLastPathComponent().path)
        self.kind = kind
        isFolder = folder
        if folder { symbol = "folder"; return }
        switch file.pathExtension.lowercased() {
        case "png", "jpg", "jpeg", "heic", "gif", "webp": symbol = "photo"
        case "mov", "mp4", "mkv": symbol = "film"
        case "m4a", "mp3", "wav", "flac": symbol = "music.note"
        case "pdf": symbol = "doc.richtext"
        case "zip", "tar", "gz": symbol = "archivebox"
        case "swift", "rs", "js", "py", "ts", "json": symbol = "chevron.left.forwardslash.chevron.right"
        default: symbol = "doc.text"
        }
    }

    init(_ item: Snippet) {
        id = item.id.uuidString
        snippet = item.id
        title = item.title
        detail = String(item.text.prefix(180)).replacingOccurrences(of: "\n", with: " ")
        kind = .snippet
        symbol = "text.quote"
    }
}

/// Use the Mac's existing index. Only paths and file types cross into the UI.
/// Each operation runs off the main thread and publishes exact matches first.
final class FileSearchIndex {
    private let root: URL
    private lazy var words = NLEmbedding.wordEmbedding(for: .english)
    private lazy var sentences = NLEmbedding.sentenceEmbedding(for: .english)
    init(root: URL = FileManager.default.homeDirectoryForCurrentUser) { self.root = root }

    private func find(_ expression: String, kind: SearchHit.Kind, limit: Int = 120) throws -> [SearchHit] {
        let date = kind == .recent ? kMDItemLastUsedDate! : kMDItemFSContentChangeDate!
        guard let query = MDQueryCreate(nil, expression as CFString, nil, [date] as CFArray) else {
            throw WorkspaceError("Try a simpler search.")
        }
        MDQuerySetSearchScope(query, [root] as CFArray, 0)
        MDQuerySetMaxCount(query, limit)
        MDQuerySetSortOptionFlagsForAttribute(query, date, kMDQueryReverseSortOrderFlag.rawValue)
        guard MDQueryExecute(query, CFOptionFlags(kMDQuerySynchronous.rawValue)) else {
            throw WorkspaceError("Spotlight is unavailable.")
        }
        let prefix = root.path + "/"
        return (0..<min(limit, MDQueryGetResultCount(query))).compactMap { index in
            guard let raw = MDQueryGetResultAtIndex(query, index) else { return nil }
            let item = Unmanaged<MDItem>.fromOpaque(raw).takeUnretainedValue()
            guard let path = MDItemCopyAttribute(item, kMDItemPath) as? String, path.hasPrefix(prefix) else { return nil }
            let relative = path.dropFirst(prefix.count)
            if relative.hasPrefix("Library/") && !relative.hasPrefix("Library/CloudStorage/")
                && !relative.hasPrefix("Library/Mobile Documents/") { return nil }
            guard !relative.split(separator: "/").contains(where: {
                $0.hasPrefix(".") || $0 == "node_modules" || $0.hasSuffix(".app")
            }) else { return nil }
            let type = MDItemCopyAttribute(item, kMDItemContentType) as? String
            let folder = type == "public.folder"
            return SearchHit(file: URL(fileURLWithPath: path, isDirectory: folder), kind: kind, folder: folder)
        }
    }

    private static func escaped(_ term: String) -> String {
        var escaped = ""
        for c in term {
            if "\\\"*?".contains(c) { escaped.append("\\") }
            escaped.append(c)
        }
        return escaped
    }
    private static let neighbors: NSCache<NSString, NSArray> = {
        let cache = NSCache<NSString, NSArray>()
        cache.countLimit = 96
        return cache
    }()
    private func related(_ terms: [String], contents: Bool, cancelled: () -> Bool) throws -> [SearchHit] {
        guard terms.count <= 5, let words else { return [] }
        let stop = ["the", "with", "from", "about", "and", "for", "that", "this", "find", "my"]
        var expanded = false
        var groups: [String] = []
        for term in terms where !stop.contains(term) {
            guard !cancelled() else { return [] }
            var options = [term]
            if term.count >= 3 && term.allSatisfy(\.isLetter) {
                let nearby: [String]
                if let cached = Self.neighbors.object(forKey: term as NSString) as? [String] {
                    nearby = cached
                } else {
                    nearby = words.neighbors(for: term, maximumCount: 4)
                        .filter { $0.1 < 0.97 && $0.0.allSatisfy(\.isLetter) }.map(\.0)
                    Self.neighbors.setObject(nearby as NSArray, forKey: term as NSString)
                }
                if !nearby.isEmpty { expanded = true; options += nearby }
            }
            groups.append("(" + options.map {
                let value = Self.escaped($0)
                let name = "kMDItemFSName == \"*\(value)*\"cd"
                return contents ? "(\(name) || kMDItemTextContent == \"\(value)\"cdw)" : name
            }.joined(separator: " || ") + ")")
        }
        guard expanded, !cancelled() else { return [] }
        let results = try find(groups.joined(separator: " && "), kind: .related, limit: 48)
        guard !cancelled(), !results.isEmpty, let sentences else { return results }
        let phrase = terms.joined(separator: " ")
        return results.map { hit in
            let title = (hit.title as NSString).deletingPathExtension
                .replacingOccurrences(of: "[-_]+", with: " ", options: .regularExpression)
            return (hit, sentences.distance(between: phrase, and: title))
        }.sorted { $0.1 < $1.1 }.map(\.0)
    }

    func search(_ input: String, contents: Bool, semantic: Bool, cancelled: () -> Bool,
                publish: ([SearchHit], Bool) -> Void) throws {
        guard !cancelled() else { return }
        let terms = input.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
        guard !terms.isEmpty else {
            let recent = try find("kMDItemLastUsedDate >= $time.today(-90) && kMDItemContentTypeTree == \"public.content\"",
                                  kind: .recent)
            publish(Array(recent.prefix(30)), true)
            return
        }
        guard terms.count <= 12, input.utf8.count <= 512, !input.utf8.contains(0) else {
            throw WorkspaceError("Use a shorter search.")
        }
        let escaped = terms.map(Self.escaped)
        let name = escaped.map { "kMDItemFSName == \"*\($0)*\"cd" }.joined(separator: " && ")
        let query = terms.joined(separator: " ")
        var hits = try find(name, kind: .name).map { hit -> (SearchHit, Int) in
            let title = hit.title.lowercased()
            return (hit, title == query ? 0 : title.hasPrefix(query) ? 1 : title.contains(query) ? 2 : 3)
        }.sorted { $0.1 < $1.1 }.prefix(40).map(\.0)
        var seen = Set(hits.map(\.id))
        guard !cancelled() else { return }
        if contents && input.count >= 2 {
            if !hits.isEmpty { publish(hits, false) }
            let text = escaped.map { "kMDItemTextContent == \"\($0)*\"cdw" }.joined(separator: " && ")
            let extra = try find(text, kind: .content)
            hits += extra.filter { seen.insert($0.id).inserted }.prefix(30)
        }
        guard !cancelled() else { return }
        if semantic && input.count >= 3 {
            if !hits.isEmpty { publish(hits, false) }
            hits += try related(terms, contents: contents, cancelled: cancelled).filter { seen.insert($0.id).inserted }.prefix(12)
        }
        if !cancelled() { publish(hits, true) }
    }
}
