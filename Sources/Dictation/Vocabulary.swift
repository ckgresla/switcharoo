import SwiftUI

/// Keep personal words in local preferences, separate from the launcher config.
struct VoiceVocabulary: Codable, Equatable {
    var words: [String] = []
    var fillers: [String]?
    var clean = true
    var language: String { Locale.autoupdatingCurrent.identifier.replacingOccurrences(of: "_", with: "-") }

    static var saved: Self {
        get {
            guard let data = UserDefaults.standard.data(forKey: "voice.vocabulary"),
                  let value = try? JSONDecoder().decode(Self.self, from: data) else { return .init() }
            return value
        }
        set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: "voice.vocabulary") }
    }
    static func lines(_ value: String) -> [String] {
        var used = Set<String>()
        return value.split(whereSeparator: \.isNewline).compactMap {
            let line = $0.trimmingCharacters(in: .whitespaces)
            return line.isEmpty || !used.insert(line.lowercased()).inserted ? nil : line
        }
    }
    func packet() throws -> Data {
        let fields: [String: Any] = ["language": language, "words": words,
                                     "fillers": fillers as Any? ?? NSNull(), "clean": clean]
        let data = try JSONSerialization.data(withJSONObject: fields)
        guard data.count <= 256_000, words.count <= 500, (fillers?.count ?? 0) <= 100,
            (words + (fillers ?? [])).allSatisfy({ $0.utf8.count <= 120 }) else {
            throw WorkspaceError("Use up to 500 names and 100 fillers, with at most 120 bytes per line.")
        }
        var count = UInt32(data.count).littleEndian
        return Data(bytes: &count, count: 4) + data
    }
}

struct VocabularyPage: View {
    let close: () -> Void
    let initial: VoiceVocabulary
    @State private var words: String
    @State private var fillers: String
    @State private var clean: Bool
    @State private var error = ""
    @State private var confirm = false
    @FocusState private var editing: Bool
    init(value: VoiceVocabulary = .saved, close: @escaping () -> Void) {
        self.close = close
        initial = value
        _words = State(initialValue: value.words.joined(separator: "\n"))
        _fillers = State(initialValue: value.fillers?.joined(separator: "\n") ?? "")
        _clean = State(initialValue: value.clean)
    }
    private var value: VoiceVocabulary {
        let custom = VoiceVocabulary.lines(fillers)
        return VoiceVocabulary(words: VoiceVocabulary.lines(words), fillers: custom.isEmpty ? nil : custom, clean: clean)
    }
    private func back() {
        if value != initial { confirm = true } else { close() }
    }
    var body: some View {
        VStack(spacing: 0) {
            PanelHeader("Voice  ·  Vocabulary", back: back) {
                Button("Save") {
                    do {
                        let options = value
                        _ = try options.packet()
                        VoiceVocabulary.saved = options
                        close()
                    } catch { self.error = error.localizedDescription }
                }.buttonStyle(ToolButton(prominent: true)).keyboardShortcut("s")
            }
            VStack(alignment: .leading, spacing: 14) {
                Text("Names and phrases").font(.headline)
                TextEditor(text: $words).scrollContentBackground(.hidden).focused($editing)
                    .padding(10).background(.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 13))
                    .accessibilityLabel("Custom words, one per line")
                Text("One per line. Use the spelling and capitalization you want to see.")
                    .font(.callout).foregroundStyle(.secondary)
                Toggle(isOn: $clean) {
                    Text("Remove filler words and stutters").font(.headline)
                    Spacer()
                }.toggleStyle(PanelToggle())
                if clean {
                    TextEditor(text: $fillers).scrollContentBackground(.hidden).frame(height: 60)
                        .padding(10).background(.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 13))
                        .accessibilityLabel("Replacement filler list")
                    Text("Leave blank for the language defaults or list your own fillers, one per line.")
                        .font(.callout).foregroundStyle(.secondary)
                }
                if !error.isEmpty { Text(error).font(.caption) }
            }.padding(24)
        }.font(.system(size: 15)).onAppear { editing = true }.onExitCommand(perform: back)
        .confirmationDialog("Discard changes?", isPresented: $confirm) {
            Button("Discard", role: .destructive, action: close)
            Button("Keep editing", role: .cancel) {}
        }
    }
}
