#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
cmake -S lib/mediaremote-adapter -B .build/mediaremote -DCMAKE_BUILD_TYPE=Release
cmake --build .build/mediaremote --target MediaRemoteAdapter --parallel 4
