# Hidden Bar

These four files are copied unmodified from the [native visibility engine](https://github.com/dwarvesf/hidden/tree/8b35f7328f96ec22d63a684e67c32d36cbc79d87/hidden/Features/StatusBar/Engine/Native) at commit 8b35f7328f96ec22d63a684e67c32d36cbc79d87. The MIT license is bundled in the app. Switcharoo owns the controls, selection of visible apps and recovery behavior. The bridge loads a private macOS 27 interface dynamically. A missing or refused API must leave the menu bar expanded.

MenuBarAgentItems.swift contains the geometry reader and owner lookup from lines 296–376 of Features/StatusBar/Layout/AccessibilityMenuBarInventory.swift at that commit, with a minimal enclosing type. It reads menu item frames and process IDs only.
