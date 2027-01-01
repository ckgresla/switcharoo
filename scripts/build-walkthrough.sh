#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/toolchain.sh
python3 -c "from PIL import Image"
app=.build/switcharoo.app/Contents/MacOS/switcharoo
"$app" --readme-preview --adaptive-preview
"$app" --readme-preview
"$app" --actions-check
"$app" --explorer-check
swift -module-cache-path "$PWD/.build/module-cache" scripts/check-preview-fields.swift
swiftc -swift-version 5 -O -module-cache-path "$PWD/.build/module-cache" scripts/render-demo.swift -o .build/render-demo
movie=".build/walkthrough-$$"
frames=$(mktemp -d .build/preview.XXXXXX)
trap 'rm -rf "$frames"' EXIT
.build/render-demo "$movie.mp4" "$frames"
python3 scripts/render-preview.py "$frames" "$movie.gif"
mv "$movie.mp4" assets/switcharoo-demo.mp4
mv "$movie.gif" assets/switcharoo-demo.gif
