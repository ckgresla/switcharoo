import AppKit

private final class SimulatedCapture: CaptureActivityMonitoring {
    var onChange: (() -> Void)?
    var isActive = false { didSet { onChange?() } }
}
private final class TestRestriction: NativeVisibilityAssertion {
    var invalidated = false
    func invalidate() { invalidated = true }
}
private final class TestVisibility: NativeVisibilityProviding {
    var isAvailable = true
    var callback: ((Result<NativeVisibilityAssertion, Error>) -> Void)?
    func activate(allowedSystemItems: [Int], allowedBundleIdentifiers: [String],
                  completion: @escaping (Result<NativeVisibilityAssertion, Error>) -> Void) {
        precondition(allowedSystemItems == (0..<64).filter { $0 != 4 && $0 != 7 } && allowedBundleIdentifiers.contains("systems.wafer.switcharoo"))
        precondition(!allowedBundleIdentifiers.contains("left") && allowedBundleIdentifiers.contains("right"))
        callback = completion
    }
}
extension App {
    func checkMenuRecovery() {
        for image in [ScoutPouch.empty, ScoutPouch.full] {
            precondition(image.isTemplate && image.size == NSSize(width: 18, height: 18))
            let pixels = NSBitmapImageRep(data: image.tiffRepresentation!)!
            let center = pixels.colorAt(x: pixels.pixelsWide / 2, y: pixels.pixelsHigh / 2)!
            precondition((center.alphaComponent > 0.5) == (image === ScoutPouch.full))
            // The pouch and its gathered top must meet without a transparent row.
            for y in (pixels.pixelsHigh / 8)..<(pixels.pixelsHigh * 7 / 8) {
                precondition((0..<pixels.pixelsWide).contains { pixels.colorAt(x: $0, y: y)!.alphaComponent > 0.4 })
            }
        }
        let display = CGRect(x: -500, y: 0, width: 500, height: 400)
        func leftOfPouch(_ x: CGFloat) -> Bool {
            MenuShade.menuIsOnLeft(CGRect(x: x, y: 378, width: 22, height: 22), boundary: -100, screen: display)
        }
        precondition(leftOfPouch(-180) && !leftOfPouch(-80) && !leftOfPouch(-610))
        precondition(!MenuShade.menuIsOnLeft(nil, boundary: -100, screen: display))
        let system = MenuShade.hiddenIDs(["com.apple.menuextra.keyboard-brightness": [32],
                                          "com.apple.menuextra.screen-mirroring": [63],
                                          "com.apple.menuextra.display": [153],
                                          "com.apple.menuextra.sound": [100]],
                                         boundary: 100, screen: CGRect(x: 0, y: 0, width: 500, height: 400))
        let excluded = Set(system.compactMap { MenuShade.systemItems[$0] })
        precondition(excluded == [4, 7])
        let hidden = MenuShade.hiddenIDs(["left": [10, 20], "mixed": [15, 120], "right": [300], "missing": [],
                                        "systems.wafer.switcharoo": [30], "com.apple.controlcenter": [40]],
                                       boundary: 100, screen: CGRect(x: 0, y: 0, width: 500, height: 400))
        precondition(hidden == ["left"])
        let bridge = TestVisibility()
        let shade = MenuShade(bridge: bridge)
        let capture = SimulatedCapture()
        shade.watchCapture(capture)
        shade.apply(hidden: hidden, owners: ["left", "right"], excluding: excluded, hideMenu: true)
        let handle = TestRestriction()
        bridge.callback?(.success(handle))
        precondition(shade.collapsed && !handle.invalidated)
        capture.isActive = true
        precondition(!shade.collapsed && handle.invalidated)
        shade.apply(hidden: hidden, owners: ["left", "right"], excluding: excluded, hideMenu: true)
        precondition(!shade.collapsed)
        capture.isActive = false
        shade.watchCapture(capture)
        shade.apply(hidden: hidden, owners: ["left", "right"], excluding: excluded, hideMenu: true)
        let stale = TestRestriction()
        shade.showAll()
        bridge.callback?(.success(stale))
        precondition(stale.invalidated && !shade.collapsed)
        // A warm monitor must not change an explicitly expanded menu.
        capture.isActive = true
        precondition(shade.message.isEmpty && !shade.collapsed)
        capture.isActive = false
        shade.apply(hidden: [], owners: [], hideMenu: true)
        precondition(shade.collapsed)
        shade.showAll()
        precondition(!shade.collapsed)
        shade.apply(hidden: hidden, owners: ["left", "right"], excluding: excluded, hideMenu: true)
        bridge.callback?(.failure(NSError(domain: "TestVisibility", code: 1)))
        precondition(!shade.collapsed && !shade.message.isEmpty)
        let helper = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/SwitcharooRecovery")
        for (bytes, expected) in [(Data(), "recovery"), (Data([0]), ""), (Data([1]), "restart")] {
            let task = Process()
            task.executableURL = helper
            task.arguments = ["--check"]
            let input = Pipe(), output = Pipe()
            task.standardInput = input
            task.standardOutput = output
            try! task.run()
            try! input.fileHandleForWriting.write(contentsOf: bytes)
            try! input.fileHandleForWriting.close()
            task.waitUntilExit()
            let result = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            precondition(task.terminationStatus == 0 && result.trimmingCharacters(in: .whitespacesAndNewlines) == expected)
        }
        print("Recovery, quit, restart, boundary, capture expansion and stale activation checks passed")
        print("Native menu bridge available:", NativeVisibilityBridge().isAvailable)
    }
}
