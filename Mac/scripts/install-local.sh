#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

app="$HOME/Applications/NOVA.app"
runtime="$HOME/Library/Application Support/NOVA/runtime"
codesign --verify --strict build/NOVA.app
test -x build/voice/whisper-cli
test -s build/voice/ggml-base-q5_1.bin
test -d build/models/manifests

mkdir -p "$HOME/Applications" "$runtime/voice"
/bin/cp -cRp build/models "$runtime/"
/bin/cp -cp build/voice/whisper-cli build/voice/ggml-base-q5_1.bin "$runtime/voice/"
/usr/bin/ditto build/NOVA.app "$app"
codesign --verify --strict "$app"
printf 'Installed %s\n' "$app"
