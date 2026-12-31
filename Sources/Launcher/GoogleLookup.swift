import Foundation

/// Only recognizes explicit requests. Building or displaying an intent is offline.
struct GoogleLookup: Equatable {
    enum Category: String {
        case weather = "Weather", stock = "Stock", flight = "Flight", directions = "Directions"
        var icon: String {
            switch self {
            case .weather: return "cloud.sun"
            case .stock: return "chart.line.uptrend.xyaxis"
            case .flight: return "airplane"
            case .directions: return "map"
            }
        }
    }
    let category: Category
    let url: URL
    var service: String { category == .directions ? "Google Maps" : "Google" }

    private static let flight = try! NSRegularExpression(
        pattern: #"^[a-z]{2}\d{1,4}(?: (?:today|tomorrow|yesterday|on .+))?$"#)
    private static let cashtag = try! NSRegularExpression(pattern: #"^\$[a-z][a-z0-9.-]{0,20}$"#)
    private static let modes = [
        "walk": "walking", "walking": "walking", "foot": "walking", "drive": "driving",
        "driving": "driving", "car": "driving", "bike": "bicycling", "biking": "bicycling",
        "cycling": "bicycling", "transit": "transit", "public transport": "transit", "train": "transit",
    ]
    static func parse(_ input: String) -> Self? {
        guard input.utf8.count <= 400, !input.contains(where: \.isNewline) else { return nil }
        let text = input.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let key = text.lowercased()
        guard key.count >= 3, !key.contains("://") else { return nil }
        let range = NSRange(key.startIndex..., in: key)
        func search(_ category: Category, _ query: String) -> Self? {
            make(category, path: "/search", items: [.init(name: "q", value: query)])
        }
        if key == "weather" || key.hasPrefix("weather ") || key.hasSuffix(" weather")
            || ["forecast ", "humidity in ", "wind in ", "temperature in ", "high temperature in ",
                "low temperature in "].contains(where: key.hasPrefix) {
            return search(.weather, text)
        }
        if key.hasPrefix("stock ") { return search(.stock, text) }
        if cashtag.firstMatch(in: key, range: range) != nil {
            return search(.stock, String(text.dropFirst()) + " stock")
        }
        if key.hasPrefix("flight ") || key.hasPrefix("flights ") { return search(.flight, text) }
        if flight.firstMatch(in: key, range: range) != nil {
            return search(.flight, text + " flight status")
        }
        guard key.contains(" to ") || key.hasPrefix("time between ") else { return nil }
        var route = text
        var mode: String?
        if let suffix = route.range(of: " by ", options: [.caseInsensitive, .backwards]) {
            mode = modes[route[suffix.upperBound...].lowercased()]
            guard mode != nil else { return nil }
            route = String(route[..<suffix.lowerBound])
        }
        if let first = route.split(separator: " ").first, let leading = modes[first.lowercased()] {
            mode = leading
            route = String(route.dropFirst(first.count + 1))
        }
        let prefixes = ["travel time ", "time ", "directions ", "distance "]
        if let prefix = prefixes.first(where: route.lowercased().hasPrefix) {
            route = String(route.dropFirst(prefix.count))
        } else if mode == nil { return nil }
        var origin: String?
        let destination: String
        if route.lowercased().hasPrefix("to ") {
            destination = String(route.dropFirst(3))
        } else {
            let between = route.lowercased().hasPrefix("between ")
            if between { route = String(route.dropFirst(8)) }
            else if route.lowercased().hasPrefix("from ") { route = String(route.dropFirst(5)) }
            guard let part = route.range(of: between ? " and " : " to ", options: .caseInsensitive) else { return nil }
            let start = String(route[..<part.lowerBound])
            guard !start.isEmpty else { return nil }
            if start.lowercased() != "here" { origin = start }
            destination = String(route[part.upperBound...])
        }
        guard !destination.isEmpty else { return nil }
        var items = [URLQueryItem(name: "api", value: "1"), .init(name: "destination", value: destination)]
        if let origin { items.append(.init(name: "origin", value: origin)) }
        if let mode { items.append(.init(name: "travelmode", value: mode)) }
        return make(.directions, path: "/maps/dir/", items: items)
    }

    private static func make(_ category: Category, path: String, items: [URLQueryItem]) -> Self? {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "www.google.com"
        components.path = path
        components.queryItems = items
        components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        guard let url = components.url, url.absoluteString.utf8.count <= 2048 else { return nil }
        return .init(category: category, url: url)
    }
}

extension GoogleLookup {
    static func isResultsURL(_ url: URL) -> Bool {
        url.scheme == "https" && url.user == nil && url.password == nil && (url.port ?? 443) == 443
            && ["www.google.com", "google.com", "maps.google.com", "consent.google.com", "finance.google.com"]
                .contains(url.host?.lowercased() ?? "")
    }
}
