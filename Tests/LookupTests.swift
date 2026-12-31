import Foundation

@main struct LookupTests {
    static func main() {
        func parameters(_ input: String, _ category: GoogleLookup.Category) -> [String: String] {
            let result = GoogleLookup.parse(input)!
            assert(result.category == category && result.url.scheme == "https" && result.url.host == "www.google.com")
            let parts = URLComponents(url: result.url, resolvingAgainstBaseURL: false)!
            assert(parts.fragment == nil && !parts.percentEncodedQuery!.contains("+"))
            return Dictionary(uniqueKeysWithValues: parts.queryItems!.map { ($0.name, $0.value!) })
        }
        assert(parameters("weather in São Paulo", .weather)["q"] == "weather in São Paulo")
        assert(parameters("weather A&B + #5", .weather) == ["q":"weather A&B + #5"])
        assert(parameters("$AAPL", .stock)["q"] == "AAPL stock")
        assert(parameters("stock bank of america", .stock)["q"] == "stock bank of america")
        assert(parameters("BA1444 tomorrow", .flight)["q"] == "BA1444 tomorrow flight status")
        assert(parameters("flight 6e5", .flight)["q"] == "flight 6e5")
        let map = parameters("time from Paris to Lyon by car", .directions)
        assert(map == ["api":"1", "origin":"Paris", "destination":"Lyon", "travelmode":"driving"])
        assert(parameters("Walking time to New York", .directions) == ["api":"1", "destination":"New York", "travelmode":"walking"])
        assert(parameters("time between A and B", .directions)["origin"] == "A")
        assert(parameters("London to Bath by public transport", .directions)["travelmode"] == "transit")
        for bad in ["$5", "USD to EUR", "now", "2e5", "time in Tokyo", "stock", "AAPL", "100 km to miles",
                    "weather in Paris\nsecret", "flight https://example.com", "15% tip on $80", "weather " + String(repeating:"x",count:401)] {
            assert(GoogleLookup.parse(bad) == nil, bad)
        }
        assert(GoogleLookup.isResultsURL(URL(string: "https://www.google.com/search?q=example")!))
        for url in ["https://google.com.example.org", "https://accounts.google.com", "http://www.google.com", "file:///example"] {
            assert(!GoogleLookup.isResultsURL(URL(string: url)!))
        }
        print("Lookup checks passed (weather, stocks, flights, travel, escaping and local calculator precedence)")
    }
}
