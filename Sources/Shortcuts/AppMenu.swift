import AppKit
import ApplicationServices
import Carbon.HIToolbox
import ServiceManagement

extension App {
    func installMenu() {
        // Even though we're LSUIElement and have no visible menu bar, the main
        // menu is what wires standard key equivalents (Cmd+A, Cmd+C, Cmd+V,
        // Cmd+X, Cmd+M, Cmd+H) into the responder chain. Custom items below
        // set their target to `self` so they fire regardless of who's first
        // responder.
        let mainMenu = NSMenu()

        let appItem = NSMenuItem()
        mainMenu.addItem(appItem)
        let appMenu = NSMenu()
        let launcher = NSMenuItem(
            title: "Open Switcharoo", action: #selector(openLauncher(_:)), keyEquivalent: " ")
        launcher.keyEquivalentModifierMask = [.option, .command]
        launcher.target = self
        launcherMenuItem = launcher
        appMenu.addItem(launcher)
        let prefs = NSMenuItem(
            title: "Settings…",
            action: #selector(openPrefs(_:)),
            keyEquivalent: ",")
        prefs.target = self
        settingsMenuItem = prefs
        appMenu.addItem(prefs)
        let launch = NSMenuItem(
            title: "Launch at Login",
            action: #selector(toggleLaunchAtLogin(_:)),
            keyEquivalent: "")
        launch.target = self
        launch.state = (SMAppService.mainApp.status == .enabled) ? .on : .off
        appMenu.addItem(launch)
        appMenu.addItem(NSMenuItem.separator())
        // Cmd+Q: when the panel is up, quit the highlighted app (canonical
        // switcher behavior — matches Cmd+M and Cmd+H). When the panel is
        // hidden, quit switcharoo itself.
        let quit = NSMenuItem(
            title: "Quit",
            action: #selector(handleQuit(_:)),
            keyEquivalent: "q")
        quit.target = self
        appMenu.addItem(quit)
        appItem.submenu = appMenu

        let editItem = NSMenuItem()
        mainMenu.addItem(editItem)
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(
            withTitle: "Cut",
            action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(
            withTitle: "Copy",
            action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(
            withTitle: "Paste",
            action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(
            withTitle: "Select All",
            action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = editMenu

        // Renamed from "Window" so AppKit doesn't auto-inject the standard
        // Minimize / Zoom / Bring All to Front items, which would shadow ours.
        let winItem = NSMenuItem()
        mainMenu.addItem(winItem)
        let winMenu = NSMenu(title: "Actions")
        winMenu.addItem(
            withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        let fullscreen = NSMenuItem(
            title: "Toggle Full Screen", action: #selector(NSWindow.toggleFullScreen(_:)), keyEquivalent: "f")
        fullscreen.keyEquivalentModifierMask = [.control, .command]
        winMenu.addItem(fullscreen)
        let minItem = NSMenuItem(
            title: "Minimize Highlighted",
            action: #selector(minimizeHighlighted(_:)),
            keyEquivalent: "m")
        minItem.target = self
        winMenu.addItem(minItem)
        let hideItem = NSMenuItem(
            title: "Hide Highlighted App",
            action: #selector(hideHighlighted(_:)),
            keyEquivalent: "h")
        hideItem.target = self
        winMenu.addItem(hideItem)
        // Cmd+Opt+Q — same key as the system Force Quit dialog. Acts on the
        // highlighted app's process, not switcharoo itself.
        let forceQuit = NSMenuItem(
            title: "Force Quit Highlighted App",
            action: #selector(forceQuitHighlighted(_:)),
            keyEquivalent: "q")
        forceQuit.keyEquivalentModifierMask = [.command, .option]
        forceQuit.target = self
        winMenu.addItem(forceQuit)
        winItem.submenu = winMenu

        NSApp.mainMenu = mainMenu
    }

    func installHotkeys() {
        var spec = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(
            GetApplicationEventTarget(),
            { (_, evt, _) -> OSStatus in
                var hkid = EventHotKeyID()
                let r = GetEventParameter(
                    evt, EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID), nil,
                    MemoryLayout<EventHotKeyID>.size, nil, &hkid)
                guard r == noErr, hkid.signature == 0x5357_524F else { return OSStatus(eventNotHandledErr) }
                if r == noErr {
                    DispatchQueue.main.async {
                        NotificationCenter.default.post(
                            name: .switcharooHotkey, object: nil,
                            userInfo: ["id": hkid.id])
                    }
                }
                return noErr
            },
            1, &spec, nil, nil)

        _ = registerSearchShortcuts()
    }
    func suspendSearchShortcuts() {
        searchHotkeys.forEach { UnregisterEventHotKey($0) }
        searchHotkeys = []
    }
    @discardableResult func registerSearchShortcuts() -> String? {
        suspendSearchShortcuts()
        searchShortcutIssue = nil
        let key = AppShortcuts.shared.configuration[.search]
        for (id, shortcut) in [(HK_FORWARD, key), (HK_REVERSE, AppShortcutConfiguration.reversed(key))] {
            var ref: EventHotKeyRef?
            let status = RegisterEventHotKey(
                shortcut.keyCode, shortcut.modifiers, EventHotKeyID(signature: 0x5357_524F, id: id),
                GetApplicationEventTarget(), OptionBits(kEventHotKeyExclusive), &ref)
            guard status == noErr, let ref else {
                suspendSearchShortcuts()
                searchShortcutIssue = "Window Search: shortcut is in use (\(status))."
                return searchShortcutIssue
            }
            searchHotkeys.append(ref)
        }
        switcharooLog("search: shortcut=\(WMRecorderButton.label(key)) registered=true")
        return nil
    }
    func updateShortcutMenu() {
        for (id, item) in [(AppShortcutID.settings, settingsMenuItem), (AppShortcutID.launcher, launcherMenuItem)]
        {
            guard let item else { continue }
            let key = AppShortcuts.shared.configuration[id]
            let name = WMRecorderButton.label(.init(keyCode: key.keyCode, modifiers: 0))
            item.keyEquivalent =
                ["Space": " ", "⇥": "\t", "↩": "\r"][name] ?? (name.count == 1 ? name.lowercased() : "")
            var flags: NSEvent.ModifierFlags = []
            if key.modifiers & 256 != 0 { flags.insert(.command) }
            if key.modifiers & 512 != 0 { flags.insert(.shift) }
            if key.modifiers & 2048 != 0 { flags.insert(.option) }
            if key.modifiers & 4096 != 0 { flags.insert(.control) }
            item.keyEquivalentModifierMask = flags
        }
    }
}
