import AppKit

final class MenuRecovery {
    static let shared = MenuRecovery()
    private var process: Process?
    private var input: FileHandle?
    private var restarting = false

    func start() {
        guard process?.isRunning != true else { return }
        let child = Process()
        child.executableURL = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/SwitcharooRecovery")
        let channel = Pipe()
        child.standardInput = channel
        do {
            try child.run()
            process = child
            input = channel.fileHandleForWriting
            DistributedNotificationCenter.default().postNotificationName(.init("systems.wafer.switcharoo.ready"),
                object: Bundle.main.bundleURL.path, userInfo: nil, deliverImmediately: true)
        } catch { NSLog("Switcharoo recovery helper unavailable: %@", error.localizedDescription) }
    }

    @objc func restart() {
        start()
        guard process?.isRunning == true else {
            let alert = NSAlert()
            alert.messageText = "Couldn’t start the restart helper."
            alert.runModal()
            return
        }
        restarting = true
        NSApp.terminate(nil)
    }

    func stop() {
        if process?.isRunning == true {
            try? input?.write(contentsOf: Data([restarting ? 1 : 0]))
        }
        try? input?.close()
    }
}
