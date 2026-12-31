import Foundation

/// Translate Org display syntax only. Keep the original string for copying,
/// snippets and detached windows. Never expand includes or run Babel blocks.
enum OrgReader {
    static func display(_ source: String) -> String {
        let normalized = source.replacingOccurrences(of: "\r\n", with: "\n")
        let lines = normalized.components(separatedBy: "\n")
        let explicit = normalized.range(of: #"(?im)^(?:#\+(?:title:|begin_|author:)|\*{2,}\s|\* (?:TODO|DONE) )"#, options: .regularExpression) != nil
        let first = lines.first(where: { !$0.isEmpty }) ?? ""
        guard explicit || first.hasPrefix("* ") && !lines.dropFirst().contains(where: { $0.hasPrefix("* ") })
        else { return normalized }
        var output = [String]()
        var end: String?
        var quote = false
        var drawer = false
        let title = normalized.range(of: #"(?im)^#\+title:"#, options: .regularExpression) != nil
        for line in lines {
            let lower = line.trimmingCharacters(in: .whitespaces).lowercased()
            if let marker = end {
                if lower == marker { end = nil; output.append("~~~") } else { output.append(line) }
                continue
            }
            if lower == ":properties:" { drawer = true; continue }
            if drawer { if lower == ":end:" { drawer = false }; continue }
            if lower.hasPrefix("#+begin_src") || lower.hasPrefix("#+begin_example") {
                end = lower.hasPrefix("#+begin_src") ? "#+end_src" : "#+end_example"
                output.append("~~~")
                continue
            }
            if lower == "#+begin_quote" { quote = true; continue }
            if lower == "#+end_quote" { quote = false; continue }
            if lower.hasPrefix("#+title:") {
                output.append("# " + line.dropFirst(8).trimmingCharacters(in: .whitespaces))
                continue
            }
            if lower.hasPrefix("#+") || lower.hasPrefix("# ") { continue }
            let stars = line.prefix { $0 == "*" }.count
            var text = line
            if stars > 0 && line.dropFirst(stars).first == " " {
                text = String(repeating: "#", count: min(6, stars + (title ? 1 : 0))) + line.dropFirst(stars)
            }
            if line.utf8.count < 16_000 {
                for (pattern, replacement) in formats {
                    let range = NSRange(text.startIndex..., in: text)
                    text = pattern.stringByReplacingMatches(in: text, range: range, withTemplate: replacement)
                }
            }
            output.append((quote ? "> " : "") + text)
        }
        return output.joined(separator: "\n")
    }
    private static let formats: [(NSRegularExpression, String)] = [
        (#"\[\[([^\]\n]+)\]\[([^\]\n]+)\]\]"#, "[$2]($1)"),
        (#"(?<!\S)\*([^\s*][^*]*?)\*(?=\W|$)"#, "**$1**"),
        (#"(?<!\S)/([^\s/][^/]*?)/(?=\W|$)"#, "*$1*"),
        (#"(?<!\S)\+([^\s+][^+]*?)\+(?=\W|$)"#, "~~$1~~"),
        (#"(?<!\S)([~=])([^\s~=][^~=]*?)\1(?=\W|$)"#, "\u{60}$2\u{60}")
    ].map { (try! NSRegularExpression(pattern: $0.0), $0.1) }
}
