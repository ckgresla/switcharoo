import AppKit

// Explicit diagnostics target a separate, disposable fixture process. AX calls
// to a window in the same process bypass IPC and invoke AppKit on the caller's
// thread; that is not a valid test of the real window-management path.
final class WindowDiagnostics {
    static let shared = WindowDiagnostics()
    private let executor = WMExecutor()
    private var results: [[String: Any]] = []
    private var index = 0
    private var frames: [CGRect] = []
    private var pid: pid_t?
    private let actions = [
        "left-half", "right-half", "maximize", "center", "chat-window", "reasonable-size", "top-left",
        "bottom-right", "grow", "undo", "redo",
    ]
    private func fixtureState() -> (pid_t, CGRect)? {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: "/tmp/switcharoo-fixture-state.json")),
            let state = try? JSONSerialization.jsonObject(with: data) as? [String: Double],
            let process = state["pid"], let x = state["x"], let y = state["y"], let w = state["width"],
            let h = state["height"], let updated = state["updated"], Date().timeIntervalSince1970 - updated < 3
        else { return nil }
        return (pid_t(process), .init(x: x, y: y, width: w, height: h))
    }
    func run() {
        guard AXIsProcessTrusted() else {
            finish(error: "Accessibility permission unavailable for the signed diagnostic app.")
            return
        }
        guard let state = fixtureState(),
            NSRunningApplication(processIdentifier: state.0)?.bundleIdentifier
                == "systems.wafer.switcharoo.fixture"
        else {
            finish(error: "Launch the disposable WindowFixture app first.")
            return
        }
        pid = state.0
        next()
    }
    private func next() {
        guard index < actions.count else {
            testLayout()
            return
        }
        guard let (pid, before) = fixtureState() else {
            finish(error: "Fixture stopped responding")
            return
        }
        let id = actions[index]
        let config = WMConfiguration()
        let screens = WindowManager.screens()
        guard let screen = WMGeometry.screen(for: before, screens: screens),
            let command = config.commands.first(where: { $0.id == id })
        else {
            finish(error: "No display or command")
            return
        }
        var expected = WMGeometry.frame(
            command, current: before, source: screen.visible, target: screen.visible, config: config)
        if id == "undo" || id == "redo", frames.count >= 2 { expected = frames[frames.count - 2] }
        executor.enqueue(
            command: command, target: .init(pid: pid, windowID: nil), screens: screens,
            cursor: WindowManager.cursor(), config: config
        ) { result in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.09) {
                guard let (_, actual) = self.fixtureState() else {
                    self.finish(error: "Fixture disappeared")
                    return
                }
                self.results.append([
                    "action": id, "passed": !result.failed && WMGeometry.near(actual, expected, tolerance: 3),
                    "milliseconds": result.milliseconds, "message": result.message,
                    "expected": NSStringFromRect(expected), "actual": NSStringFromRect(actual),
                ])
                self.frames.append(actual)
                self.index += 1
                self.next()
            }
        }
    }
    private func testLayout() {
        guard let (pid, before) = fixtureState() else {
            finish(error: "Fixture disappeared")
            return
        }
        let screens = WindowManager.screens()
        let config = WMConfiguration()
        executor.capture(apps: [(pid, "systems.wafer.switcharoo.fixture", "WindowFixture")], screens: screens) {
            captured in
            self.results.append(["action": "capture-layout", "passed": captured.count == 1, "milliseconds": 0])
            guard captured.count == 1 else {
                self.finish(error: "Expected one fixture window")
                return
            }
            let scene = WMScene(name: "Fixture layout", windows: captured)
            var configToValidate = config
            configToValidate.scenes = [scene]
            do { _ = try configToValidate.validated() } catch {
                self.finish(error: error.localizedDescription)
                return
            }
            self.executor.enqueue(
                command: config.commands.first { $0.id == "left-half" }!, target: .init(pid: pid, windowID: nil),
                screens: screens, cursor: WindowManager.cursor(), config: config
            ) { result in
                self.results.append([
                    "action": "move-before-restore", "passed": !result.failed, "milliseconds": result.milliseconds,
                ])
                self.executor.restore(
                    scene: scene, screens: screens, cursor: WindowManager.cursor(), config: config,
                    apps: ["systems.wafer.switcharoo.fixture": pid]
                ) { result in
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
                        let actual = self.fixtureState()?.1 ?? .zero
                        self.results.append([
                            "action": "restore-layout",
                            "passed": !result.failed && WMGeometry.near(actual, before, tolerance: 3),
                            "milliseconds": result.milliseconds, "actual": NSStringFromRect(actual),
                            "expected": NSStringFromRect(before),
                        ])
                        self.testNativeWindow()
                    }
                }
            }
        }
    }
    private func testNativeWindow() {
        ToolWindowHost.shared.show(.schedule, preview: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            guard let window = ToolWindowHost.shared.nativeWindow(nil) else {
                self.finish(error: "Tool window did not become key")
                return
            }
            let before = window.frame
            let config = WMConfiguration()
            let target = WMTarget(
                pid: ProcessInfo.processInfo.processIdentifier, windowID: CGWindowID(window.windowNumber))
            let screens = WindowManager.screens()
            let cursor = WindowManager.cursor()
            let move = NativeWindowMoves.shared.perform(
                config.commands.first { $0.id == "right-half" }!, target: target, screens: screens, cursor: cursor,
                config: config)
            let moved = window.frame
            self.results.append([
                "action": "native-tool-placement", "passed": !move.failed && moved != before,
                "milliseconds": move.milliseconds,
            ])
            let undo = NativeWindowMoves.shared.perform(
                config.commands.first { $0.id == "undo" }!, target: target, screens: screens, cursor: cursor,
                config: config)
            self.results.append([
                "action": "native-tool-undo",
                "passed": !undo.failed && WMGeometry.near(window.frame, before, tolerance: 3),
                "milliseconds": undo.milliseconds,
            ])
            let redo = NativeWindowMoves.shared.perform(
                config.commands.first { $0.id == "redo" }!, target: target, screens: screens, cursor: cursor,
                config: config)
            self.results.append([
                "action": "native-tool-redo",
                "passed": !redo.failed && WMGeometry.near(window.frame, moved, tolerance: 3),
                "milliseconds": redo.milliseconds,
            ])
            self.results.append([
                "action": "native-tool-in-switcher",
                "passed": listWindows().contains {
                    $0.windowID == CGWindowID(window.windowNumber) && $0.pid == target.pid
                }, "milliseconds": 0,
            ])
            self.finish()
        }
    }
    private func finish(error: String? = nil) {
        var report: [String: Any] = [
            "tests": results, "font": SwitcharooTypography.font(size: 14).fontName,
            "passed": error == nil && results.count == actions.count + 7
                && results.allSatisfy { $0["passed"] as? Bool == true },
        ]
        if let error { report["error"] = error }
        if let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: URL(fileURLWithPath: "/tmp/switcharoo-window-smoke-test.json"), options: .atomic)
        }
        if let pid, let app = NSRunningApplication(processIdentifier: pid),
            app.bundleIdentifier == "systems.wafer.switcharoo.fixture"
        {
            app.terminate()
        }
        NSApp.terminate(nil)
    }
}

extension WindowDiagnostics {
    func checkFullscreen(_ pid: pid_t) {
        let state = URL(fileURLWithPath: "/tmp/switcharoo-fixture-state.json")
        let desktop = NSWindow(
            contentRect: .init(x: 180, y: 200, width: 380, height: 120), styleMask: [.titled], backing: .buffered,
            defer: false)
        desktop.title = "Switcharoo · Desktop test"
        desktop.isReleasedWhenClosed = false
        desktop.orderFront(nil)
        Task { @MainActor in
            var report: [String: Any] = ["passed": false, "error": "Fixture did not enter fullscreen"]
            for _ in 0..<90 {
                try? await Task.sleep(nanoseconds: 50_000_000)
                guard let data = try? Data(contentsOf: state),
                    let fixture = try? JSONDecoder().decode([String: Double].self, from: data),
                    fixture["pid"] == Double(pid), fixture["fullscreen"] == 1,
                    let id = fixture["id"], let library = fixture["library"], library > 0,
                    NSRunningApplication(processIdentifier: pid)?.bundleIdentifier
                        == "systems.wafer.switcharoo.fixture"
                else { continue }
                WindowIndex.shared.refresh(only: pid)
                try? await Task.sleep(nanoseconds: 150_000_000)
                let start = CACurrentMediaTime()
                let rows = listWindows().filter { $0.pid == pid }
                func hasPair(_ records: [WindowRecord]) -> Bool {
                    let targets = records.filter { $0.pid == pid }
                    return targets.count == 2 && Set(targets.map(\.windowID)) == [CGWindowID(id), CGWindowID(library)]
                }
                let match = hasPair(rows)
                report = [
                    "passed": match, "appFound": !rows.isEmpty, "exactWindow": match,
                    "trusted": AXIsProcessTrusted(), "milliseconds": 1000 * (CACurrentMediaTime() - start),
                ]
                if match {
                    desktop.makeKeyAndOrderFront(nil)
                    NSApp.activate(ignoringOtherApps: true)
                    try? await Task.sleep(nanoseconds: 1_000_000_000)
                    let onscreen =
                        CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]]
                        ?? []
                    let onCurrentSpace = onscreen.contains {
                        $0[kCGWindowNumber as String] as? CGWindowID == CGWindowID(id)
                    }
                    WindowIndex.shared.refresh(only: pid)
                    try? await Task.sleep(nanoseconds: 200_000_000)
                    let otherSpace = hasPair(listWindows())
                    report["bothWindows"] = otherSpace
                    report["offSpace"] = !onCurrentSpace
                    report["availableAfterSwitch"] = otherSpace
                    report["passed"] = !onCurrentSpace && otherSpace
                    break
                }
            }
            if let data = try? JSONSerialization.data(withJSONObject: report, options: .sortedKeys) {
                try? data.write(to: URL(fileURLWithPath: "/tmp/switcharoo-fullscreen.json"), options: .atomic)
            }
            NSApp.terminate(nil)
        }
    }
}

extension WindowDiagnostics {
    /// Read-only. No window titles, user identifiers, activation or desktop captures.
    func measureIndex() {
        WindowIndex.shared.start()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.85) {
            var samples = [Double]()
            var rows = [WindowRecord]()
            for _ in 0..<41 {
                let start = CACurrentMediaTime()
                rows = listWindows()
                samples.append(1000 * (CACurrentMediaTime() - start))
            }
            let first = samples.removeFirst()
            samples.sort()
            let emacs = rows.filter { $0.appName.lowercased().contains("emacs") }.count
            print(String(format: "Window index ms first %.2f, median %.2f, p95 %.2f. Rows %d, Emacs %d, AX %d",
                         first, samples[20], samples[37], rows.count, emacs, AXIsProcessTrusted() ? 1 : 0))
            // Crossing the former one-second freshness threshold must never
            // remove an app. Compare only processes that are still running.
            let expected = NSWorkspace.shared.runningApplications.filter {
                $0.activationPolicy == .regular && $0.processIdentifier != getpid()
                    && !isSystemHelperPath($0.bundleURL?.path ?? "")
            }
            func verify(_ records: [WindowRecord]) {
                let groups = Dictionary(grouping: records, by: \.pid)
                for app in expected where !app.isTerminated {
                    precondition(groups[app.processIdentifier] != nil, "Missing running app")
                }
                if let i = CommandLine.arguments.firstIndex(of: "--expect-windows") {
                    let ids = CommandLine.arguments.dropFirst(i + 1).compactMap { CGWindowID($0) }
                    precondition(!ids.isEmpty && groups.values.contains { group in
                        Set(group.map(\.windowID)) == Set(ids) && group.allSatisfy { !$0.title.isEmpty }
                    }, "Expected titled sibling windows missing")
                }
                for group in groups.values {
                    precondition(Set(group.map(\.windowID)).count == group.count, "Duplicate window")
                    precondition(group.count == 1 || group.allSatisfy { $0.windowID != 0 }, "Redundant fallback")
                }
            }
            verify(rows)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                verify(listWindows())
                WindowIndex.shared.refresh()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                    verify(listWindows())
                    print("App coverage and unique targets passed before and after refresh")
                    NSApp.terminate(nil)
                }
            }
        }
    }
}

extension WindowDiagnostics {
    func checkTarget(pid: pid_t?) {
        precondition(WindowTarget.preferred([]) == nil)
        precondition(WindowTarget.preferred([(false, false)]) == 0)
        precondition(WindowTarget.preferred([(false, true), (true, false)]) == 1)
        precondition(WindowTarget.preferred([(false, false), (false, true)]) == 1)
        precondition(WindowTarget.preferred([(false, false), (false, false)]) == nil)
        precondition(WindowTarget.preferred([(true, false), (true, false)]) == nil)
        for dark in [false, true] {
            let message = WindowTarget.Issue.disabled.message(app: "Emacs")
            let view = WindowNotice(message, maxWidth: 440, radius: 22)
            let panel = NSPanel(contentRect: view.bounds, styleMask: [.borderless, .nonactivatingPanel],
                                backing: .buffered, defer: false)
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            panel.contentView = view
            view.layoutSubtreeIfNeeded()
            precondition(!panel.isVisible && view.frame.height < 50 && view.frame.width < 360)
            let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
            view.cacheDisplay(in: view.bounds, to: bitmap)
            let file = "/tmp/switcharoo-window-notice-" + (dark ? "dark" : "light") + ".png"
            try! bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: file))
        }
        print("Window selection and offscreen notice checks passed")
        guard let pid, pid > 0, pid != getpid() else { exit(0) }
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let target = try WindowTarget.resolve(.init(pid: pid, windowID: nil))
                guard let id = axID(target.element), let frame = WMExecutor.rect(target.element) else { exit(2) }
                let exact = try WindowTarget.resolve(.init(pid: pid, windowID: id))
                precondition(axID(exact.element) == id)
                do {
                    _ = try WindowTarget.resolve(.init(pid: pid, windowID: .max))
                    fatalError("Unexpected fallback for a missing ID")
                } catch WindowTarget.Issue.missingSelection {}
                print("Resolved focused and exact window", id, frame, "Rejected stale ID")
                exit(0)
            } catch { print("Window access:", error); exit(1) }
        }
    }
}
