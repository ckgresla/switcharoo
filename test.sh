#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
source scripts/toolchain.sh
mkdir -p .build
swiftc -O -swift-version 5 -module-cache-path "$PWD/.build/module-cache" Sources/Windows/WindowGeometry.swift Tests/WindowGeometryTests.swift -o .build/window-geometry-tests
.build/window-geometry-tests
swiftc -swift-version 5 -module-cache-path "$PWD/.build/module-cache" Sources/Workspace/CountdownState.swift Tests/CountdownTests.swift -o .build/countdown-tests
.build/countdown-tests
swiftc -swift-version 5 -module-cache-path "$PWD/.build/module-cache" Sources/Calculator/ExchangeRates.swift Sources/Calculator/RateConversionModel.swift Sources/Launcher/LauncherUsage.swift Tests/ExchangeRatesTests.swift -o .build/exchange-rate-tests
.build/exchange-rate-tests
swiftc -swift-version 5 -module-cache-path "$PWD/.build/module-cache" Sources/Launcher/LauncherPlacement.swift Tests/LauncherPlacementTests.swift -o .build/launcher-placement-tests
.build/launcher-placement-tests

swiftc -swift-version 5 -module-cache-path "$PWD/.build/module-cache" Sources/Launcher/LauncherSearch.swift Sources/Launcher/LauncherUsage.swift Tests/LauncherNameTests.swift -o .build/launcher-name-tests
.build/launcher-name-tests

swiftc -swift-version 5 -module-cache-path "$PWD/.build/module-cache" Sources/Windows/WindowGeometry.swift Sources/Shortcuts/AppShortcutConfiguration.swift Tests/AppShortcutTests.swift -o .build/app-shortcut-tests
.build/app-shortcut-tests

swiftc -swift-version 5 -module-cache-path "$PWD/.build/module-cache" Sources/Launcher/LauncherPlacement.swift Sources/Workspace/Workspace.swift Tests/WorkspaceTests.swift -o .build/workspace-tests
.build/workspace-tests
swiftc -swift-version 5 -module-cache-path "$PWD/.build/module-cache" Sources/Dictation/VoiceArchive.swift Sources/Dictation/VoiceSession.swift Tests/VoiceArchiveTests.swift -o .build/voice-archive-tests
.build/voice-archive-tests
swiftc -swift-version 5 -module-cache-path "$PWD/.build/module-cache" Sources/Switcher/WindowEligibility.swift Tests/WindowEligibilityTests.swift -o .build/window-eligibility-tests
.build/window-eligibility-tests
swiftc -swift-version 5 -module-cache-path "$PWD/.build/module-cache" Sources/Launcher/GoogleLookup.swift Tests/LookupTests.swift -o .build/lookup-tests
.build/lookup-tests

if [[ "${FILE_SEARCH_TEST:-0}" == 1 ]]; then
    swiftc -swift-version 5 -module-cache-path "$PWD/.build/module-cache" Sources/Launcher/LauncherPlacement.swift \
        Sources/Workspace/Workspace.swift Sources/Launcher/FileSearch.swift Tests/FileSearchTests.swift -o .build/file-search-tests
    .build/file-search-tests
fi
