#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build/browser-runtime
cp Browser/{package.json,package-lock.json} build/browser-runtime/
npm ci --prefix build/browser-runtime --cache "$PWD/build/npm-cache" --ignore-scripts --no-audit --no-fund
