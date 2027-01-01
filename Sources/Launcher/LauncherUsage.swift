import Foundation

struct LauncherUsage: Codable, Equatable {
    // Preserve existing favorites and compatibility with previous installations.
    private enum CodingKeys: String, CodingKey { case favorites = "pinned", counts, lastUsed }
    var favorites: [String] = []
    var counts: [String: Int] = [:]
    var lastUsed: [String: Date] = [:]
    mutating func record(_ id: String, at date: Date = Date()) {
        counts[id] = min(counts[id, default: 0] + 1, 1_000_000_000)
        lastUsed[id] = date
    }
    mutating func toggleFavorite(_ id: String) {
        if favorites.contains(id) { favorites.removeAll { $0 == id } }
        else { favorites.append(id) }
    }
    func hasRanking(_ id: String) -> Bool { counts[id] != nil || lastUsed[id] != nil }
    mutating func resetRanking(_ id: String) {
        counts[id] = nil
        lastUsed[id] = nil
    }
    func ranked(available: [String]) -> [String] {
        let priority = Dictionary(favorites.enumerated().map { ($0.element, $0.offset) }, uniquingKeysWith: min)
        let original = Dictionary(available.enumerated().map { ($0.element, $0.offset) }, uniquingKeysWith: min)
        return Array(Set(available)).sorted { a, b in
            let pa = priority[a] ?? Int.max
            let pb = priority[b] ?? Int.max
            if pa != pb { return pa < pb }
            if counts[a, default: 0] != counts[b, default: 0] {
                return counts[a, default: 0] > counts[b, default: 0]
            }
            if lastUsed[a, default: .distantPast] != lastUsed[b, default: .distantPast] {
                return lastUsed[a, default: .distantPast] > lastUsed[b, default: .distantPast]
            }
            return original[a, default: 0] < original[b, default: 0]
        }
    }
}

/// Kept separate from the window so preferences survive dismissals and app restarts.
struct LauncherPreferences {
    let defaults: UserDefaults
    var usage: LauncherUsage {
        get {
            guard let data = defaults.data(forKey: "launcher.usage"),
                let saved = try? JSONDecoder().decode(LauncherUsage.self, from: data)
            else { return LauncherUsage() }
            return saved
        }
        nonmutating set {
            if let data = try? JSONEncoder().encode(newValue) { defaults.set(data, forKey: "launcher.usage") }
        }
    }
}
