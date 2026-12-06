#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

app="/Applications/Rova.app"
runtime="$HOME/Library/Application Support/Rova/runtime"
codesign --verify --strict build/Rova.app
test -x build/Rova.app/Contents/Resources/voice/whisper-cli

# Models downloaded during development come along, so the installed app doesn't download them again.
if [[ -d build/models/manifests ]]; then
    mkdir -p "$runtime"
    /bin/cp -cRp build/models "$runtime/"
fi
/usr/bin/ditto build/Rova.app "$app"
codesign --verify --strict "$app"
printf 'Installed %s\n' "$app"
