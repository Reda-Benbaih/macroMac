#!/bin/bash
# Builds Macro.app into ./build
set -euo pipefail
cd "$(dirname "$0")"

swift build -c release

APP="build/Macro.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/MacroApp "$APP/Contents/MacOS/Macro"
cp Info.plist "$APP/Contents/Info.plist"
codesign --force --sign - "$APP"

echo "Built $(pwd)/$APP"
