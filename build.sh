#!/bin/bash
# Rebuild the same macOS application that Xcode runs, using the Release scheme.
set -euo pipefail
cd "$(dirname "$0")"
stage=$(mktemp -d "$PWD/.cargo-build.XXXXXX")
trap 'rm -rf "$stage"' EXIT
xcodebuild -project Cargo.xcodeproj -scheme Cargo -configuration Release \
    -destination "platform=macOS,arch=$(uname -m)" -derivedDataPath "$stage" build
app="$stage/Build/Products/Release/Cargo.app"
codesign --verify --strict "$app"
if [ -e Cargo.app ]; then
    if [ ! -f Cargo.app/Contents/Info.plist ] || [ "$(plutil -extract CFBundleIdentifier raw Cargo.app/Contents/Info.plist)" != "local.cargo.studio" ]; then
        echo "Ya existe otra aplicación llamada Cargo.app." >&2
        exit 1
    fi
    mv Cargo.app "$stage/previous.app"
fi
mv "$app" .
echo "Cargo.app está lista."
