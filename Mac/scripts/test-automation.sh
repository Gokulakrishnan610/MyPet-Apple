#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
swiftc -module-cache-path "$PWD/build/module-cache" -swift-version 5 \
    Sources/Automation.swift Sources/SwiftSyntax.swift Sources/ModelClient.swift Sources/QuickAction.swift Sources/WakePhrase.swift Sources/WakeListener.swift Sources/Voice.swift Sources/LocalRuntime.swift Tests/AutomationChecks.swift \
    -o build/nova-automation-checks
./build/nova-automation-checks
