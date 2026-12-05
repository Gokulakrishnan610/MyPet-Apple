#!/bin/bash
# Checks the request planner's rules and the password guard. No model or network needed.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
sources=()
for file in Sources/*.swift; do [[ "$file" == Sources/App.swift ]] || sources+=("$file"); done
swiftc -parse-as-library -module-cache-path "$PWD/build/module-cache" -Xlinker -weak_framework -Xlinker FoundationModels -swift-version 5 \
    "${sources[@]}" Shared/*.swift Tests/PlannerChecks.swift -o build/planner-checks 2>&1 | grep -E "error:" || true
cp Assets/models.json build/models.json
./build/planner-checks
