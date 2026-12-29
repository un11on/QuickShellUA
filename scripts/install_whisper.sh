#!/usr/bin/env bash
# Rootless cross-distro installer for whisper-cli (whisper.cpp) + ggml-base.bin.
# Emits machine-readable progress lines: STAGE:<step>:<percent>:<message>
set -euo pipefail

BIN_DIR="$HOME/.local/bin"
BIN_PATH="$BIN_DIR/whisper-cli"
MODEL_DIR="$HOME/.local/share/whisper"
MODEL_PATH="$MODEL_DIR/ggml-base.bin"
MODEL_URL="https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-base.bin"
MIN_MODEL_BYTES=$((100 * 1024 * 1024))

stage() {
    printf 'STAGE:%s:%s:%s\n' "$1" "$2" "$3"
}

TMP_DIR=""
cleanup() {
    if [[ -n "$TMP_DIR" && -d "$TMP_DIR" ]]; then
        rm -rf "$TMP_DIR"
    fi
}
trap cleanup EXIT

mkdir -p "$BIN_DIR" "$MODEL_DIR"

# ============================================================================
# Stage 1: whisper-cli binary
# ============================================================================
EXISTING_BIN=""
if [[ -x "$BIN_PATH" ]]; then
    EXISTING_BIN="$BIN_PATH"
elif command -v whisper-cli >/dev/null 2>&1; then
    EXISTING_BIN="$(command -v whisper-cli)"
fi

if [[ -n "$EXISTING_BIN" ]]; then
    stage "binary" 50 "whisper-cli already installed"
else
    for tool in git cmake; do
        if ! command -v "$tool" >/dev/null 2>&1; then
            echo "ERROR: '$tool' is required to build whisper-cli" >&2
            exit 1
        fi
    done
    if ! command -v c++ >/dev/null 2>&1 && ! command -v g++ >/dev/null 2>&1 && ! command -v clang++ >/dev/null 2>&1; then
        echo "ERROR: C++ compiler (c++/g++/clang++) is required to build whisper-cli" >&2
        exit 1
    fi

    TMP_DIR="$(mktemp -d "${XDG_RUNTIME_DIR:-/tmp}/qsua-whisper-build.XXXXXX")"

    stage "clone" 10 "Cloning whisper.cpp..."
    git clone --depth 1 https://github.com/ggml-org/whisper.cpp.git "$TMP_DIR/src" >/dev/null 2>&1

    stage "configure" 22 "Configuring CMake..."
    cmake -S "$TMP_DIR/src" -B "$TMP_DIR/build" \
        -DCMAKE_BUILD_TYPE=Release \
        -DBUILD_SHARED_LIBS=OFF \
        -DWHISPER_BUILD_TESTS=OFF \
        -DWHISPER_BUILD_EXAMPLES=ON >/dev/null 2>&1

    stage "build" 35 "Building whisper-cli..."
    JOBS="$(nproc 2>/dev/null || echo 4)"
    cmake --build "$TMP_DIR/build" --target whisper-cli -j "$JOBS" >/dev/null 2>&1

    BUILT_BIN=""
    for cand in "$TMP_DIR/build/bin/whisper-cli" "$TMP_DIR/build/whisper-cli"; do
        if [[ -x "$cand" ]]; then
            BUILT_BIN="$cand"
            break
        fi
    done
    if [[ -z "$BUILT_BIN" ]]; then
        echo "ERROR: whisper-cli binary not found after build" >&2
        exit 1
    fi

    install -m 755 "$BUILT_BIN" "$BIN_PATH.tmp"
    mv -f "$BIN_PATH.tmp" "$BIN_PATH"
    "$BIN_PATH" --help >/dev/null 2>&1 || true
    stage "binary" 55 "whisper-cli installed"
fi

# ============================================================================
# Stage 2: ggml-base.bin model (>100 MB)
# ============================================================================
MODEL_SIZE=0
if [[ -f "$MODEL_PATH" ]]; then
    MODEL_SIZE="$(stat -c%s "$MODEL_PATH" 2>/dev/null || echo 0)"
fi

if [[ "$MODEL_SIZE" -ge "$MIN_MODEL_BYTES" ]]; then
    stage "model" 95 "ggml-base.bin already present"
else
    if ! command -v curl >/dev/null 2>&1; then
        echo "ERROR: 'curl' is required to download ggml-base.bin" >&2
        exit 1
    fi
    stage "model" 60 "Downloading ggml-base.bin (~148 MB)..."
    PART_PATH="$MODEL_PATH.part"
    rm -f "$PART_PATH"
    curl -fL --retry 3 --speed-limit 1024 --speed-time 30 -o "$PART_PATH" "$MODEL_URL" >/dev/null 2>&1
    PART_SIZE="$(stat -c%s "$PART_PATH" 2>/dev/null || echo 0)"
    if [[ "$PART_SIZE" -lt "$MIN_MODEL_BYTES" ]]; then
        rm -f "$PART_PATH"
        echo "ERROR: downloaded ggml-base.bin is too small (${PART_SIZE} bytes)" >&2
        exit 1
    fi
    mv -f "$PART_PATH" "$MODEL_PATH"
    stage "model" 95 "ggml-base.bin verified"
fi

stage "done" 100 "Voice dictation ready"
echo "DONE"
exit 0
