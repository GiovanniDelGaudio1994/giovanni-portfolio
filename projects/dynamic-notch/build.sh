#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
if [[ "$(uname -s)" != Darwin ]]; then
    echo "La build richiede macOS e Xcode 26." >&2
    exit 1
fi
swift build -c release
binary_dir="$(swift build -c release --show-bin-path)"
app="dist/Dynamic Notch.app"
mkdir -p "$app/Contents/MacOS"
cp "$binary_dir/DynamicNotch" "$app/Contents/MacOS/DynamicNotch"
cp Info.plist "$app/Contents/Info.plist"
codesign --force --sign - "$app"
echo "$PWD/$app"
