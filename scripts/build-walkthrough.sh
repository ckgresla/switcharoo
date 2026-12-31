#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/toolchain.sh
.build/switcharoo.app/Contents/MacOS/switcharoo --readme-preview
swift -module-cache-path "$PWD/.build/module-cache" scripts/check-preview-fields.swift
swiftc -swift-version 5 -O -module-cache-path "$PWD/.build/module-cache" scripts/render-demo.swift -o .build/render-demo
movie=".build/walkthrough-$$.mp4"
.build/render-demo "$movie"
mv "$movie" assets/switcharoo-demo.mp4
for name in launcher calculator schedule timers; do
    cp "/tmp/switcharoo-readme-$name.png" "assets/$name.png"
done
cp /tmp/switcharoo-readme-compact.png assets/launcher-compact.png
cp /tmp/switcharoo-readme-settings.png assets/switcharoo-light.png
cp /tmp/switcharoo-readme-dark.png assets/switcharoo-dark.png
cp /tmp/switcharoo-style-option-tab.png assets/window-switcher.png
