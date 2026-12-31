import AppKit
import ApplicationServices
import Carbon.HIToolbox
import Combine

struct WMTarget {
    let pid: pid_t
    let windowID: CGWindowID?
}
struct WMOutcome {
    var message: String
    var milliseconds: Double
    var failed: Bool
}
private struct WMHistory {
    var undo: [CGRect] = []
    var redo: [CGRect] = []
    var lastFrame: CGRect?
    var lastCommand: String?
    var cycle = 0
    var touched = Date()
}

// A separate serial executor owns all AX operations and window history. No
// accessibility calls, disk I/O, or geometry work run on the keyboard tap.
final class WMExecutor {
    private let queue = DispatchQueue(label: "systems.wafer.switcharoo.window-moves", qos: .userInteractive)
    private var history: [String: WMHistory] = [:]
    private let lock = NSLock()
    private var pending = 0
    private let bridge: (@convention(c) (AXUIElement, UnsafeMutablePointer<CGWindowID>) -> AXError)? = {
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "_AXUIElementGetWindow") else {
            return nil
        }
        return unsafeBitCast(
            symbol, to: (@convention(c) (AXUIElement, UnsafeMutablePointer<CGWindowID>) -> AXError).self)
    }()
    static func value(_ element: AXUIElement, _ attribute: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        return value
    }
    static func rect(_ element: AXUIElement) -> CGRect? {
        rect(axValues(element, [kAXPositionAttribute, kAXSizeAttribute]))
    }
    private static func rect(_ values: [String: AnyObject]) -> CGRect? {
        guard let position = values[kAXPositionAttribute], CFGetTypeID(position) == AXValueGetTypeID(),
            let size = values[kAXSizeAttribute], CFGetTypeID(size) == AXValueGetTypeID()
        else { return nil }
        var p = CGPoint.zero
        var s = CGSize.zero
        guard AXValueGetValue(position as! AXValue, .cgPoint, &p), AXValueGetValue(size as! AXValue, .cgSize, &s),
            p.x.isFinite, p.y.isFinite, s.width.isFinite, s.height.isFinite, s.width > 0, s.height > 0
        else { return nil }
        return .init(origin: p, size: s)
    }
    private func window(_ target: WMTarget) -> AXUIElement? {
        let app = AXUIElementCreateApplication(target.pid)
        AXUIElementSetMessagingTimeout(app, 0.2)
        if let id = target.windowID, id != 0 {
            guard let windows = Self.value(app, kAXWindowsAttribute) as? [AXUIElement] else { return nil }
            return windows.first { window in
                var candidate: CGWindowID = 0
                return bridge?(window, &candidate) == .success && candidate == id
            }
        }
        for attribute in [kAXFocusedWindowAttribute, kAXMainWindowAttribute] {
            if let value = Self.value(app, attribute), CFGetTypeID(value) == AXUIElementGetTypeID() {
                return (value as! AXUIElement)
            }
        }
        return nil
    }
    private func identity(_ window: AXUIElement, pid: pid_t) -> String? {
        var id: CGWindowID = 0
        guard bridge?(window, &id) == .success, id != 0 else { return nil }
        // The process launch time prevents history being inherited after pid reuse.
        let launch = NSRunningApplication(processIdentifier: pid)?.launchDate?.timeIntervalSince1970 ?? 0
        return "\(pid):\(launch):\(id)"
    }
    func enqueue(
        command: WMCommand, target: WMTarget, screens: [WMScreen], cursor: CGPoint, config: WMConfiguration,
        completion: @escaping (WMOutcome) -> Void
    ) {
        if target.pid == ProcessInfo.processInfo.processIdentifier {
            DispatchQueue.main.async {
                completion(
                    NativeWindowMoves.shared.perform(
                        command, target: target, screens: screens, cursor: cursor, config: config))
            }
            return
        }
        lock.lock()
        // Never accumulate an unbounded key-repeat backlog behind a hung app.
        if pending >= 4 {
            lock.unlock()
            return
        }
        pending += 1
        lock.unlock()
        let submitted = DispatchTime.now().uptimeNanoseconds
        queue.async {
            let result = self.perform(command, target: target, screens: screens, cursor: cursor, config: config)
            let ms = Double(DispatchTime.now().uptimeNanoseconds - submitted) / 1_000_000
            self.lock.lock()
            self.pending -= 1
            self.lock.unlock()
            DispatchQueue.main.async { completion(.init(message: result.0, milliseconds: ms, failed: result.1)) }
        }
    }
    private func perform(
        _ command: WMCommand, target: WMTarget, screens: [WMScreen], cursor: CGPoint, config: WMConfiguration
    ) -> (String, Bool) {
        guard target.pid != ProcessInfo.processInfo.processIdentifier else {
            return ("Choose a window outside Switcharoo.", true)
        }
        guard AXIsProcessTrusted() else {
            return ("Allow Accessibility access in System Settings to move windows.", true)
        }
        guard let window = window(target) else { return ("No movable window in the selected app.", true) }
        AXUIElementSetMessagingTimeout(window, 0.2)
        let values = axValues(window, [kAXRoleAttribute, kAXSubroleAttribute, "AXFullScreen",
            kAXPositionAttribute, kAXSizeAttribute])
        guard values[kAXRoleAttribute] as? String == kAXWindowRole,
            values[kAXSubroleAttribute] as? String != kAXSystemDialogSubrole
        else { return ("No movable window in the selected app.", true) }
        if command.operation == .fullscreen {
            let full = values["AXFullScreen"] as? Bool ?? false
            let result = AXUIElementSetAttributeValue(
                window, "AXFullScreen" as CFString, full ? kCFBooleanFalse : kCFBooleanTrue)
            return result == .success
                ? (full ? "Left fullscreen" : "Entered fullscreen", false)
                : ("This window does not support fullscreen.", true)
        }
        guard values["AXFullScreen"] as? Bool != true else {
            return ("Leave fullscreen before resizing this window.", true)
        }
        guard let before = Self.rect(values), let source = WMGeometry.screen(for: before, screens: screens) else {
            return ("Could not read this window's bounds or display.", true)
        }
        var positionable = DarwinBoolean(false)
        guard AXUIElementIsAttributeSettable(window, kAXPositionAttribute as CFString, &positionable) == .success,
            positionable.boolValue
        else { return ("This window cannot be moved.", true) }
        var p = command.placement
        if command.operation == .nextDisplay {
            p.display = .next
            p.displayID = nil
        }
        if command.operation == .previousDisplay {
            p.display = .previous
            p.displayID = nil
        }
        var destination = WMGeometry.destination(p, source: source, screens: screens, cursor: cursor)
        let key = identity(window, pid: target.pid)
        var record = key.flatMap { history[$0] } ?? WMHistory()
        // Manual movement ends the previous placement sequence, including redo.
        if let last = record.lastFrame, !WMGeometry.near(last, before) {
            record.lastCommand = nil
            record.cycle = 0
            record.redo = []
        }
        var cycle = 0
        if record.lastCommand == command.id, let last = record.lastFrame, WMGeometry.near(last, before) {
            cycle = record.cycle + 1
            if ["left-half", "right-half"].contains(command.id), config.repeatedHalfMovesDisplay,
                !config.cycleHalves || cycle % 3 == 0
            {
                var adjacent = p
                adjacent.display = command.id == "left-half" ? .previous : .next
                destination = WMGeometry.destination(adjacent, source: source, screens: screens, cursor: cursor)
            }
        }
        var desired = WMGeometry.frame(
            command, current: before, source: source.visible, target: destination.visible, config: config,
            cycle: cycle)
        if command.operation == .undo || command.operation == .redo {
            guard key != nil else { return ("Window history is unavailable for this window.", true) }
            guard let previous = (command.operation == .undo ? record.undo : record.redo).last else {
                return ("No window move to \(command.operation == .undo ? "undo" : "redo").", true)
            }
            destination = WMGeometry.screen(for: previous, screens: screens) ?? source
            desired = WMGeometry.clamp(previous, inside: destination.visible)
        }
        if WMGeometry.near(before, desired, tolerance: 0.5) {
            record.lastCommand = command.id
            record.lastFrame = before
            record.cycle = cycle
            if let key { history[key] = record }
            return (command.name, false)
        }
        var resizable = DarwinBoolean(false)
        let canResize =
            AXUIElementIsAttributeSettable(window, kAXSizeAttribute as CFString, &resizable) == .success
            && resizable.boolValue
        if !canResize {
            desired.origin = WMGeometry.alignAcceptedSize(
                before.size, desired: desired, anchor: p.anchor, screen: destination.visible)
            desired.size = before.size
        }
        let (setResult, accepted) = apply(
            window, desired: desired, anchor: p.anchor, screen: destination.visible,
            resize: canResize && before.size != desired.size, crossingDisplay: source.id != destination.id)
        guard let after = accepted ?? Self.rect(window) else {
            return ("The app stopped responding while moving its window.", true)
        }
        let changed = !WMGeometry.near(before, after, tolerance: 0.5)
        if changed {
            switch command.operation {
            case .undo:
                record.undo.removeLast()
                record.redo.append(before)
            case .redo:
                record.redo.removeLast()
                record.undo.append(before)
            default:
                record.undo.append(before)
                record.redo = []
            }
            record.undo = Array(record.undo.suffix(30))
            record.redo = Array(record.redo.suffix(30))
        }
        record.lastFrame = after
        record.lastCommand = command.id
        record.cycle = cycle
        record.touched = Date()
        if let key { history[key] = record }
        if history.count > 128, let oldest = history.min(by: { $0.value.touched < $1.value.touched })?.key {
            history.removeValue(forKey: oldest)
        }
        if !changed && !WMGeometry.near(after, desired) {
            return ("The app did not accept the requested window bounds (AX \(setResult.rawValue)).", true)
        }
        if !WMGeometry.near(after, desired, tolerance: 3) {
            return ("\(command.name) — adjusted to the app's supported size", false)
        }
        return (command.name, false)
    }
    // Size → position → size handles clamping at the old position, even on one display.
    // This sequence is also used by Rectangle;
    // see THIRD_PARTY_NOTICES.md. Only retry when the readback differs.
    private func apply(
        _ window: AXUIElement, desired: CGRect, anchor: WMAnchor, screen: CGRect, resize: Bool,
        crossingDisplay: Bool
    ) -> (AXError, CGRect?) {
        func size() -> AXError {
            guard resize else { return .success }
            var s = desired.size
            guard let v = AXValueCreate(.cgSize, &s) else { return .failure }
            return AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, v)
        }
        func position(_ point: CGPoint) -> AXError {
            var p = point
            guard let v = AXValueCreate(.cgPoint, &p) else { return .failure }
            return AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, v)
        }
        var result = size()
        let moved = position(desired.origin)
        if moved != .success { result = moved }
        var measured = Self.rect(window)
        if resize, crossingDisplay || measured?.size != desired.size {
            let sized = size()
            if sized != .success { result = sized }
            measured = Self.rect(window)
        }
        if let accepted = measured, !WMGeometry.near(accepted, desired) {
            let aligned = WMGeometry.alignAcceptedSize(
                accepted.size, desired: desired, anchor: anchor, screen: screen)
            if hypot(accepted.minX - aligned.x, accepted.minY - aligned.y) > 1 { _ = position(aligned); measured = nil }
        }
        return (result, measured)
    }

    func capture(
        apps: [(pid_t, String, String)], screens: [WMScreen], visibleIDs: Set<CGWindowID>? = nil,
        completion: @escaping ([WMSceneWindow]) -> Void
    ) {
        queue.async {
            var captured: [WMSceneWindow] = []
            for (pid, bundle, name) in apps {
                let app = AXUIElementCreateApplication(pid)
                AXUIElementSetMessagingTimeout(app, 0.15)
                guard let windows = Self.value(app, kAXWindowsAttribute) as? [AXUIElement] else { continue }
                for (index, window) in windows.enumerated() {
                    AXUIElementSetMessagingTimeout(window, 0.15)
                    guard Self.value(window, kAXRoleAttribute) as? String == kAXWindowRole,
                        Self.value(window, kAXMinimizedAttribute) as? Bool != true,
                        Self.value(window, "AXFullScreen") as? Bool != true,
                        let capturedFrame = Self.rect(window),
                        let screen = WMGeometry.screen(for: capturedFrame, screens: screens), captured.count < 64
                    else { continue }
                    if let visibleIDs {
                        var id: CGWindowID = 0
                        guard self.bridge?(window, &id) == .success, visibleIDs.contains(id) else { continue }
                    }
                    let r = WMGeometry.clamp(capturedFrame, inside: screen.visible)
                    let p = WMPlacement(
                        width: .percent(Double(r.width / screen.visible.width) * 100),
                        height: .percent(Double(r.height / screen.visible.height) * 100), anchor: .topLeft,
                        offsetX: .percent(Double((r.minX - screen.visible.minX) / screen.visible.width) * 100),
                        offsetY: .percent(Double((r.minY - screen.visible.minY) / screen.visible.height) * 100),
                        displayID: screen.id, useGaps: false)
                    captured.append(
                        .init(
                            bundleID: bundle, appName: name,
                            title: Self.value(window, kAXTitleAttribute) as? String ?? "", ordinal: index,
                            placement: p))
                }
            }
            DispatchQueue.main.async { completion(captured) }
        }
    }
    func restore(
        scene: WMScene, screens: [WMScreen], cursor: CGPoint, config: WMConfiguration, apps: [String: pid_t],
        completion: @escaping (WMOutcome) -> Void
    ) {
        queue.async {
            let start = DispatchTime.now().uptimeNanoseconds
            var count = 0
            var skipped = 0
            var used = Set<String>()
            for item in scene.windows {
                guard let pid = apps[item.bundleID] else {
                    skipped += 1
                    continue
                }
                let app = AXUIElementCreateApplication(pid)
                AXUIElementSetMessagingTimeout(app, 0.2)
                guard let windows = Self.value(app, kAXWindowsAttribute) as? [AXUIElement] else {
                    skipped += 1
                    continue
                }
                let candidates = windows.enumerated().filter { index, w in
                    Self.value(w, kAXRoleAttribute) as? String == kAXWindowRole
                        && !used.contains("\(pid):\(index)")
                }
                let match =
                    candidates.first {
                        !item.title.isEmpty && Self.value($0.element, kAXTitleAttribute) as? String == item.title
                    }
                    ?? candidates.first { $0.offset == item.ordinal }
                guard let match else {
                    skipped += 1
                    continue
                }
                var id: CGWindowID = 0
                guard self.bridge?(match.element, &id) == .success else {
                    skipped += 1
                    continue
                }
                used.insert("\(pid):\(match.offset)")
                let command = WMCommand(id: "scene-\(item.id)", name: scene.name, placement: item.placement)
                if self.perform(
                    command, target: .init(pid: pid, windowID: id), screens: screens, cursor: cursor,
                    config: config
                ).1 {
                    skipped += 1
                } else {
                    count += 1
                }
            }
            let ms = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
            DispatchQueue.main.async {
                completion(
                    .init(
                        message:
                            "Restored \(count) window\(count == 1 ? "" : "s")\(skipped > 0 ? "; \(skipped) unavailable" : "")",
                        milliseconds: ms, failed: count == 0))
            }
        }
    }
}
