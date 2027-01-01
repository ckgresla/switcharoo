#!/bin/bash
# Non-interactive by default. No install, model download or permission prompts.
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/toolchain.sh
target=.build/switcharoo.app/Contents/MacOS
manifest=lib/handy/Cargo.toml
cargo fmt --manifest-path "$manifest" -- --check
cargo test --manifest-path "$manifest" --release --locked
./test.sh
./build.sh --build-only
codesign --verify --deep --strict .build/switcharoo.app
./test-calculator.sh
"$target/switcharoo" --default-workspace >.build/default-workspace.json
"$target/switcharoo" --validate-workspace .build/default-workspace.json
"$target/switcharoo-voice" --models | python3 -c 'import json,sys; d=json.load(sys.stdin); assert d["selected"] in [m["id"] for m in d["models"]]'
"$target/switcharoo" --workspace-checks
"$target/switcharoo" --explorer-check
"$target/switcharoo" --actions-check
"$target/switcharoo" --menu-check
"$target/switcharoo" --wm-target-check
"$target/switcharoo" --index-benchmark
if [[ "${VOICE_TEST:-0}" == 1 ]]; then
    python3 scripts/check-voice.py "$target/switcharoo-voice"
fi
if [[ "${DESKTOP_TESTS:-0}" == 1 ]]; then
    ./scripts/check-desktop.sh
fi
