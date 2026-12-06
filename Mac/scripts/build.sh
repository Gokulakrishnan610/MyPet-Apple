#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build/Rova.app/Contents/{MacOS,Resources}
app=build/Rova.app/Contents
cp Assets/Info.plist "$app/Info.plist"
cp Assets/{models.json,rova.svg} "$app/Resources/"
iconset="$PWD/build/AppIcon.iconset"
rm -rf "$iconset" && mkdir -p "$iconset"
for size in 16 32 128 256 512; do
    sips -z $size $size Assets/Icon/Rova-Mac-1024.png --out "$iconset/icon_${size}x${size}.png" >/dev/null
    sips -z $((size * 2)) $((size * 2)) Assets/Icon/Rova-Mac-1024.png --out "$iconset/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$iconset" -o "$app/Resources/AppIcon.icns"
if [[ ! -d build/browser-runtime/node_modules/playwright-core ]] || ! cmp -s Browser/package-lock.json build/browser-runtime/package-lock.json; then
    bash scripts/setup-browser.sh
fi
mkdir -p "$app/Resources/Browser"
cp Browser/worker.cjs "$app/Resources/Browser/"
/usr/bin/ditto build/browser-runtime/node_modules/playwright-core "$app/Resources/Browser/node_modules/playwright-core"
# Everything Rova needs at run time ships inside the app, so a copy installed from the DMG works with no setup:
# the speech engine and its model, the Ollama model server, and Node.js for the browser helper.
[[ -x build/voice/whisper-cli && -s build/voice/ggml-base-q5_1.bin ]] || bash scripts/setup-voice.sh
mkdir -p "$app/Resources/voice" "$app/Resources/bin"
/bin/cp -cp build/voice/whisper-cli build/voice/ggml-base-q5_1.bin "$app/Resources/voice/"
ollama="${ROVA_OLLAMA:-$(for f in /Applications/Ollama.app/Contents/Resources/ollama /opt/homebrew/bin/ollama /usr/local/bin/ollama; do [[ -x $f ]] && echo "$f" && break; done)}"
[[ -n "$ollama" ]] || { echo "Install Ollama (ollama.com) on this build Mac, or set ROVA_OLLAMA=/path/to/ollama" >&2; exit 1; }
lipo "$ollama" -thin "$(uname -m)" -output "$app/Resources/bin/ollama" 2>/dev/null || /bin/cp -p "$ollama" "$app/Resources/bin/ollama"
node="${ROVA_NODE:-$(command -v node || true)}"
[[ -x "$node" ]] || { echo "Install Node.js on this build Mac, or set ROVA_NODE=/path/to/node" >&2; exit 1; }
/bin/cp -p "$node" "$app/Resources/bin/node"
swiftc -module-cache-path "$PWD/build/module-cache" -Xlinker -weak_framework -Xlinker FoundationModels -O -swift-version 5 -target "$(uname -m)-apple-macos13.0" Sources/*.swift ../Shared/*.swift -o "$app/MacOS/Rova"
# A real signing identity keeps Rova's identity stable across builds, so macOS keeps its permissions.
# Falls back to ad-hoc signing, where Screen Recording and Accessibility must be re-allowed after each build.
identity="${ROVA_SIGN_IDENTITY:-$(security find-identity -v -p codesigning 2>/dev/null | awk '/Apple Development|Developer ID Application/ {print $2; exit}')}"
for helper in "$app"/Resources/bin/* "$app/Resources/voice/whisper-cli"; do
    codesign --force --sign "${identity:--}" "$helper"
done
codesign --force --sign "${identity:--}" build/Rova.app
