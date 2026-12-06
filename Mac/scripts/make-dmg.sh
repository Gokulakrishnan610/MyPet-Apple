#!/bin/bash
# Builds Rova and packs it into build/Rova.dmg: open it and drag Rova to Applications.
# The app carries its speech engine, Ollama and Node.js, so nothing else needs installing.
# Models are downloaded inside the app on first launch (Setup → Download recommended).
set -euo pipefail
cd "$(dirname "$0")/.."
bash scripts/build.sh
stage=build/dmg
rm -rf "$stage" build/Rova.dmg && mkdir -p "$stage"
/usr/bin/ditto build/Rova.app "$stage/Rova.app"
ln -s /Applications "$stage/Applications"
hdiutil create -volname Rova -srcfolder "$stage" -fs HFS+ -format UDZO -ov build/Rova.dmg >/dev/null
rm -rf "$stage"
printf 'Made %s (%s)\n' build/Rova.dmg "$(du -h build/Rova.dmg | cut -f1)"
