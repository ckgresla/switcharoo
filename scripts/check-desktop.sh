#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
export STARTED_NS=$(python3 -c 'import time; print(time.time_ns())')
binary=".build/switcharoo.app/Contents/MacOS/switcharoo"
for test in focus-regression focus-handoff-regression launcher-responsiveness; do
    "$binary" "--$test"
done
python3 - <<'PY'
from pathlib import Path
import json, os
for name in ["focus-regression","focus-handoff-regression","responsiveness"]:
    path = Path("/tmp/switcharoo-"+name+".json")
    assert path.stat().st_mtime_ns >= int(os.environ["STARTED_NS"]), f"Stale report at {path}"
    report = json.loads(path.read_text())
    if name == "responsiveness":
        assert all(report[k] for k in ["finderInCompletedCatalog", "nowResult", "urlSelected","urlClearsCalculator"]), report
        print("now query to layout median",report["medianMilliseconds"],"ms")
        assert report["medianMilliseconds"] < 100, report
    else:
        assert report["passed"], report
        print(name,report["count"],"checks passed")
PY
./scripts/check-windows.sh
