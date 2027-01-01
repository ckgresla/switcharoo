import Foundation

enum LauncherSearch {
    /// Keep explicitly resolved and running apps even when they live outside scan roots.
    static func applicationURLs(in roots: [URL], including known: [URL]) -> [URL] {
        var urls: [URL] = []
        var seen = Set<String>()
        func append(_ url: URL) {
            let canonical = url.resolvingSymlinksInPath().standardizedFileURL
            guard canonical.pathExtension.lowercased() == "app",
                FileManager.default.fileExists(atPath: canonical.path), seen.insert(canonical.path).inserted
            else { return }
            urls.append(canonical)
        }
        known.forEach(append)
        for root in roots {
            guard
                let enumerator = FileManager.default.enumerator(
                    at: root, includingPropertiesForKeys: [.isDirectoryKey],
                    options: [.skipsHiddenFiles, .skipsPackageDescendants])
            else { continue }
            for case let url as URL in enumerator where url.pathExtension.lowercased() == "app" { append(url) }
        }
        return urls
    }

    static func applicationName(_ candidates: [String?], url: URL) -> String {
        for candidate in candidates {
            if let name = candidate?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty { return name }
        }
        return url.deletingPathExtension().lastPathComponent
    }

    /// Candidates arrive in learned order; relevance wins, then learned order breaks ties.
    static func matchingIndices(_ query: String, in candidates: [(title: String, keywords: String)]) -> [Int] {
        SearchKey.matches(query, in: candidates.map { SearchKey($0.title, $0.keywords) })
    }

    /// Recognize web addresses without treating arbitrary search text as a URL.
    static func webURL(_ input: String) -> URL? {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !text.contains(where: { $0.isWhitespace || $0.isNewline }),
            !text.contains("\\")
        else { return nil }
        let explicit = text.contains("://")
        let address = explicit ? text : "https://" + text
        guard let parts = URLComponents(string: address),
            let scheme = parts.scheme?.lowercased(), ["http", "https"].contains(scheme),
            parts.user == nil, parts.password == nil,
            let host = parts.host, !host.isEmpty,
            parts.port.map({ (1...65535).contains($0) }) ?? true,
            let url = parts.url
        else { return nil }
        if !explicit {
            let labels = host.split(separator: ".", omittingEmptySubsequences: false)
            let domain =
                labels.count >= 2
                && labels.allSatisfy { label in
                    !label.isEmpty && label.first != "-" && label.last != "-"
                        && label.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" }
                } && labels.last!.count >= 2 && labels.last!.allSatisfy { $0.isLetter }
            let ipv4 = labels.count == 4 && labels.allSatisfy { Int($0).map { (0...255).contains($0) } ?? false }
            guard domain || ipv4 || host.lowercased() == "localhost" else { return nil }
        }
        return url
    }

    static func normalized(_ value: String) -> String {
        value.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current).lowercased()
    }
    static func score(_ query: String, in title: String, keywords: String = "") -> Int? {
        SearchKey(title, keywords).score(normalized(query).trimmingCharacters(in: .whitespacesAndNewlines))
    }
}

/// Fold searchable fields once per catalog revision. The learned order within
/// each bucket is stable, so no per-keystroke comparison sort is needed.
struct SearchKey {
    private let title: String
    private let text: String
    init(_ name: String, _ keywords: String) {
        title = LauncherSearch.normalized(name)
        text = title + " " + LauncherSearch.normalized(keywords)
    }
    func score(_ query: String) -> Int? {
        if query.isEmpty || title == query { return 0 }
        if title.hasPrefix(query) { return 1 }
        if title.contains(query) { return 2 }
        if query.split(whereSeparator: \.isWhitespace).allSatisfy({ text.contains($0) }) { return 3 }
        var cursor = title.startIndex
        for character in query where !character.isWhitespace {
            guard let found = title[cursor...].firstIndex(of: character) else { return nil }
            cursor = title.index(after: found)
        }
        return 5
    }
    static func matches(_ query: String, in keys: [Self], favoriteCount: Int = 0) -> [Int] {
        let term = LauncherSearch.normalized(query).trimmingCharacters(in: .whitespacesAndNewlines)
        // Favorites lead matching results, except that an exact title always wins.
        // Only available favorites occupy the leading range of the ranked catalog.
        let offset = favoriteCount > 0 ? 5 : 0
        var buckets = [[Int]](repeating: [], count: 6 + offset)
        for (index, key) in keys.enumerated() {
            if let rank = key.score(term) {
                let group = index < favoriteCount || rank == 0 ? 0 : offset
                buckets[rank + group].append(index)
            }
        }
        return buckets.flatMap { $0 }
    }
}
