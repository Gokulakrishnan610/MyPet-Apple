#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ -d build/models ]]; then export OLLAMA_MODELS="$PWD/build/models"; fi
export OLLAMA_HOST=127.0.0.1:11435
export OLLAMA_NUM_PARALLEL=1
export OLLAMA_MAX_LOADED_MODELS=1
export OLLAMA_KEEP_ALIVE=0
export OLLAMA_NO_CLOUD=1
exec ollama serve
