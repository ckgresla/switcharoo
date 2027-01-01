import AppKit

// This tiny process waits on its parent pipe without a timer or a status
// item. Only an unexpected EOF needs an independent menu bar UI.
final class RecoveryMenu: NSObject {
    private let bundle: URL
    private var status: NSStatusItem?
    private var opening = false
    init(_ bundle: URL) { self.bundle = bundle }

    func show() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.autosaveName = "SwitcharooRecovery"
        if let logo = NSImage(contentsOf: bundle.appendingPathComponent("Contents/Resources/MenuKangaroo.png")) {
            logo.size = NSSize(width: 18, height: 18)
            logo.isTemplate = true
            logo.accessibilityDescription = "Restart Switcharoo"
            item.button?.image = logo
        } else { item.button?.title = "S" }
        item.button?.toolTip = "Switcharoo stopped"
        let menu = NSMenu()
        menu.addItem(withTitle: "Switcharoo stopped", action: nil, keyEquivalent: "")
        menu.addItem(withTitle: "Restart Switcharoo", action: #selector(restart), keyEquivalent: "").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Dismiss", action: #selector(finish), keyEquivalent: "").target = self
        item.menu = menu
        status = item
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(finish),
            name: .init("systems.wafer.switcharoo.ready"), object: bundle.path)
        if NSWorkspace.shared.runningApplications.contains(where: {
            $0.processIdentifier != getpid() && $0.bundleURL?.path == bundle.path
        }) { finish() }
    }

    @objc func finish() { NSApp.terminate(nil) }

    @objc func restart() {
        guard !opening else { return }
        opening = true
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        NSWorkspace.shared.openApplication(at: bundle, configuration: configuration) { app, error in
            DispatchQueue.main.async {
                if app != nil && error == nil { self.finish(); return }
                self.opening = false
                if self.status == nil { self.show() }
                self.status?.menu?.items.first?.title = "Couldn’t reopen Switcharoo"
            }
        }
    }
}

let instruction = FileHandle.standardInput.readDataToEndOfFile().first
if instruction == 0 { exit(0) }
if CommandLine.arguments.contains("--check") {
    print(instruction == 1 ? "restart" : "recovery")
    exit(0)
}
let path = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL
let bundle = path.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
guard bundle.pathExtension == "app" else { exit(1) }
for _ in 0..<100 where getppid() != 1 { usleep(30_000) }
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let menu = RecoveryMenu(bundle)
DispatchQueue.main.async {
    if instruction == 1 { menu.restart() } else { menu.show() }
}
app.run()
