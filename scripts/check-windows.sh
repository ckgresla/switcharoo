#!/bin/bash
# Opt-in only. Creates a disposable app, exercises a real Space, then exits.
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/toolchain.sh
fixture="$PWD/.build/WindowFixture.app"
export STARTED_NS=$(python3 -c 'import time; print(time.time_ns())')
binary="$PWD/.build/switcharoo.app/Contents/MacOS/switcharoo"
mkdir -p "$fixture/Contents/MacOS"
cat > "$fixture/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>fixture</string>
<key>CFBundleIdentifier</key><string>systems.wafer.switcharoo.fixture</string>
<key>CFBundleName</key><string>WindowFixture</string>
<key>CFBundlePackageType</key><string>APPL</string>
</dict></plist>
PLIST
swiftc -parse-as-library -module-cache-path "$PWD/.build/module-cache" Tests/WindowFixture.swift -o "$fixture/Contents/MacOS/fixture"
codesign --force --sign - "$fixture"
"$fixture/Contents/MacOS/fixture" --fullscreen &
pid=$!
trap 'kill "$pid" 2>/dev/null || true' EXIT
"$binary" --fullscreen-test "$pid"
wait "$pid" || true
trap - EXIT
"$fixture/Contents/MacOS/fixture" &
pid=$!
trap 'kill "$pid" 2>/dev/null || true' EXIT
sleep 1
"$binary" --wm-smoke-test
python3 - <<'PY'
import json, os
from pathlib import Path
for name in ["fullscreen", "window-smoke-test"]:
    path = Path("/tmp/switcharoo-"+name+".json")
    assert path.stat().st_mtime_ns >= int(os.environ["STARTED_NS"]), f"Stale report at {path}"
    report = json.loads(path.read_text())
    print(name,report.get("error",report["passed"]))
    assert report["passed"], report
PY
