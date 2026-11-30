#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build/voice
source_dir="$PWD/build/voice/whisper.cpp-1.8.2"
model="$PWD/build/voice/ggml-base-q5_1.bin"
digest=422f1ae452ade6f30a004d7e5c6a43195e4433bc370bf23fac9cc591f01a8898
if [[ ! -x build/voice/whisper-cli ]]; then
    if [[ ! -f "$source_dir/CMakeLists.txt" ]]; then
        curl --fail --location --retry 3 https://codeload.github.com/ggml-org/whisper.cpp/tar.gz/refs/tags/v1.8.2 \
            -o build/voice/whisper-source.tar.gz
        tar -xzf build/voice/whisper-source.tar.gz -C build/voice
    fi
    cmake -S "$source_dir" -B "$source_dir/build" -DCMAKE_BUILD_TYPE=Release \
        -DGGML_CCACHE=OFF -DBUILD_SHARED_LIBS=OFF -DGGML_METAL=OFF -DWHISPER_BUILD_TESTS=OFF
    cmake --build "$source_dir/build" --config Release --target whisper-cli --parallel 2
    cp "$source_dir/build/bin/whisper-cli" build/voice/whisper-cli
fi
if [[ ! -f "$model" ]] || ! printf '%s  %s\n' "$digest" "$model" | shasum -a 256 --check --status; then
    curl --fail --location --retry 3 \
        https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-base-q5_1.bin -o "$model.download"
    printf '%s  %s\n' "$digest" "$model.download" | shasum -a 256 --check
    mv "$model.download" "$model"
fi
