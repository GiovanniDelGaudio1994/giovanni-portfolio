#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
if [[ "$(uname -s)" != Darwin ]]; then
    echo "La build richiede macOS e Xcode 26." >&2
    exit 1
fi
arch_flags=()
if [[ "${1:-}" == "--universal" ]]; then
    arch_flags=(--arch arm64 --arch x86_64)
fi
swift build -c release ${arch_flags[@]+"${arch_flags[@]}"}
binary_dir="$(swift build -c release ${arch_flags[@]+"${arch_flags[@]}"} --show-bin-path)"
app="dist/Dynamic Notch.app"
mkdir -p "$app/Contents/MacOS"
cp "$binary_dir/DynamicNotch" "$app/Contents/MacOS/DynamicNotch"
cp Info.plist "$app/Contents/Info.plist"
if [[ "${1:-}" == "--universal" ]]; then
    lipo -verify_arch arm64 x86_64 "$app/Contents/MacOS/DynamicNotch"
fi
codesign --force --sign - "$app"
echo "$PWD/$app"
