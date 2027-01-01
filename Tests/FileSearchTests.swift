import Foundation
import NaturalLanguage

/// Run on an indexed volume. Only synthetic test files are searched.
@main struct FileSearchTests {
    static func main() throws {
        let base = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
        let root = base.appendingPathComponent("SwitcharooSearch-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        for (name, body) in [("Billing statement", "Customer balances"), ("Vehicle repair", "Service dates"),
                             ("Studio", "Notes from the studio"), ("Field notes", "A studio in winter")] {
            try body.write(to: root.appendingPathComponent(name + ".txt"), atomically: true, encoding: .utf8)
        }
        let cloud = root.appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs/Art & Design", isDirectory: true)
        let folder = cloud.appendingPathComponent("Gallery864", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try "Gallery864".write(to: root.appendingPathComponent("References.txt"), atomically: true, encoding: .utf8)
        precondition(FileSearchLocations.requestAccess(to: cloud))
        precondition(!FileSearchLocations.requestAccess(to: root.appendingPathComponent("absent")))
        let drive = FileSearchLocations.drive
        precondition(FileSearchLocations.displayPath(drive.path) == "iCloud Drive")
        precondition(FileSearchLocations.displayPath(drive.path + "/Art") == "iCloud Drive/Art")
        precondition(!FileSearchLocations.displayPath(drive.path + "Extra").hasPrefix("iCloud Drive"))
        let importer = Process()
        importer.executableURL = URL(fileURLWithPath: "/usr/bin/mdimport")
        importer.arguments = ["-i", root.path]
        try importer.run()
        importer.waitUntilExit()
        precondition(importer.terminationStatus == 0)
        let index = FileSearchIndex(root: root)
        func search(_ query: String, contents: Bool = true, semantic: Bool = false) throws -> [SearchHit] {
            var hits = [SearchHit]()
            var finished = false
            try index.search(query, contents: contents, semantic: semantic, cancelled: { false }) { items, done in
                precondition(items.starts(with: hits))
                hits = items
                finished = done
            }
            precondition(finished && Set(hits.map(\.id)).count == hits.count)
            return hits
        }
        var matches = [SearchHit]()
        let deadline = Date().addingTimeInterval(45)
        repeat {
            matches = try search("studio")
            if matches.map(\.kind) == [.name, .content] { break }
            Thread.sleep(forTimeInterval: 0.5)
        } while Date() < deadline
        guard matches.map(\.kind) == [.name, .content] else {
            throw WorkspaceError("Spotlight did not return both test documents. Check indexing on the test volume.")
        }
        let folderDeadline = Date().addingTimeInterval(15)
        var gallery: [SearchHit] = []
        repeat {
            gallery = try search(" gallery864 ")
            if gallery.count == 2 { break }
            Thread.sleep(forTimeInterval: 0.25)
        } while Date() < folderDeadline
        precondition(gallery.map(\.kind) == [.name, .content])
        precondition(gallery.first?.symbol == "folder" && gallery.first?.url?.path == folder.path)
        let prefix = try search("GALLERY86", contents: false)
        precondition(prefix.map(\.id) == [folder.path])
        print("iCloud-style folder names, paths and ranking before content matches passed")
        let names = try search("studio", contents: false)
        precondition(names.map(\.title) == ["Studio.txt"])
        let literal = try search("invoice")
        precondition(literal.isEmpty)
        if NLEmbedding.wordEmbedding(for: .english) != nil {
            let invoice = try search("invoice", semantic: true)
            let car = try search("car", contents: false, semantic: true)
            precondition(invoice.contains { $0.title == "Billing statement.txt" && $0.kind == .related })
            precondition(car.contains { $0.title == "Vehicle repair.txt" && $0.kind == .related })
            print("Local semantic matches passed for invoice and car")
        }
        try index.search("studio", contents: true, semantic: true, cancelled: { true }) { _, _ in
            fatalError("Cancelled search published results")
        }
        print("Spotlight file name, full text, duplicate suppression, scope and cancellation passed")
    }
}
