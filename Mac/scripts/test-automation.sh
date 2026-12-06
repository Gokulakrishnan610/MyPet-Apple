#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
swiftc -module-cache-path "$PWD/build/module-cache" -swift-version 5 \
    Sources/Automation.swift Sources/SwiftSyntax.swift Sources/ModelClient.swift Sources/RenameMigration.swift Sources/QuickAction.swift ../Shared/WakePhrase.swift ../Shared/AppleModel.swift Sources/WakeListener.swift Sources/Voice.swift Sources/LocalRuntime.swift Tests/AutomationChecks.swift \
    -o build/rova-automation-checks
./build/rova-automation-checks
