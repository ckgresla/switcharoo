#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
source scripts/toolchain.sh
APP_BINARY="${1:-$PWD/.build/switcharoo.app/Contents/MacOS/switcharoo}"
python3 Tests/CalculatorWorkerTests.py "$APP_BINARY"
swiftc -swift-version 5 -module-cache-path "$PWD/.build/module-cache" Sources/Calculator/CalculatorEngine.swift Sources/Calculator/SoulverCalculator.swift Tests/CalculatorEngineTests.swift -F "$PWD/.build/dependencies/SoulverCore-3.5.1/SoulverCore.xcframework/macos-arm64_x86_64" -framework SoulverCore -Xlinker -rpath -Xlinker "$PWD/.build/dependencies/SoulverCore-3.5.1/SoulverCore.xcframework/macos-arm64_x86_64" -framework JavaScriptCore -o .build/calculator-engine-tests
.build/calculator-engine-tests "$APP_BINARY"

swiftc -swift-version 5 -module-cache-path "$PWD/.build/module-cache" Sources/Calculator/CalculatorEngine.swift Sources/Calculator/SoulverCalculator.swift Sources/Workspace/SystemTime.swift Sources/Calculator/CalculatorModel.swift Sources/Calculator/CalculatorGraph.swift Sources/Calculator/ExchangeRates.swift Tests/CalculatorModelTests.swift -F "$PWD/.build/dependencies/SoulverCore-3.5.1/SoulverCore.xcframework/macos-arm64_x86_64" -framework SoulverCore -Xlinker -rpath -Xlinker "$PWD/.build/dependencies/SoulverCore-3.5.1/SoulverCore.xcframework/macos-arm64_x86_64" -framework JavaScriptCore -framework AppKit -o .build/calculator-model-tests
.build/calculator-model-tests
