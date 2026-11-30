#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
sources=()
for file in Sources/*.swift; do
    [[ "$file" == Sources/App.swift ]] || sources+=("$file")
done
swiftc -module-cache-path "$PWD/build/module-cache" -Xlinker -weak_framework -Xlinker FoundationModels -swift-version 5 \
    "${sources[@]}" ../Shared/*.swift Tests/CompanionSmoke.swift -o build/companion-smoke
cp Assets/models.json build/models.json
./build/companion-smoke
