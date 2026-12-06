#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build/NOVA.app/Contents/{MacOS,Resources}
app=build/NOVA.app/Contents
cp Assets/Info.plist "$app/Info.plist"
cp Assets/{models.json,nova.svg} "$app/Resources/"
iconset="$PWD/build/AppIcon.iconset"
rm -rf "$iconset" && mkdir -p "$iconset"
for size in 16 32 128 256 512; do
    sips -z $size $size Assets/Icon/NOVA-Mac-1024.png --out "$iconset/icon_${size}x${size}.png" >/dev/null
    sips -z $((size * 2)) $((size * 2)) Assets/Icon/NOVA-Mac-1024.png --out "$iconset/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$iconset" -o "$app/Resources/AppIcon.icns"
if [[ ! -d build/browser-runtime/node_modules/playwright-core ]] || ! cmp -s Browser/package-lock.json build/browser-runtime/package-lock.json; then
    bash scripts/setup-browser.sh
fi
mkdir -p "$app/Resources/Browser"
cp Browser/worker.cjs "$app/Resources/Browser/"
/usr/bin/ditto build/browser-runtime/node_modules/playwright-core "$app/Resources/Browser/node_modules/playwright-core"
swiftc -module-cache-path "$PWD/build/module-cache" -Xlinker -weak_framework -Xlinker FoundationModels -O -swift-version 5 -target "$(uname -m)-apple-macos13.0" Sources/*.swift ../Shared/*.swift -o "$app/MacOS/NOVA"
# A real signing identity keeps NOVA's identity stable across builds, so macOS keeps its permissions.
# Falls back to ad-hoc signing, where Screen Recording and Accessibility must be re-allowed after each build.
identity="${NOVA_SIGN_IDENTITY:-$(security find-identity -v -p codesigning 2>/dev/null | awk '/Apple Development|Developer ID Application/ {print $2; exit}')}"
codesign --force --sign "${identity:--}" build/NOVA.app
