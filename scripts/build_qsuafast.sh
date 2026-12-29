#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
SRC_DIR="$ROOT_DIR/native/qsua-fast"
BUILD_DIR="$SRC_DIR/build"
OUT_DIR="${1:-$ROOT_DIR/plugins/QsuaFast}"

# --- Toolchain & Qt6 preflight ---
if ! command -v cmake >/dev/null 2>&1; then
    echo "QsuaFast: cmake not found; install cmake to build the native C++ plugin." >&2
    exit 1
fi

if ! command -v c++ >/dev/null 2>&1 && ! command -v g++ >/dev/null 2>&1 && ! command -v clang++ >/dev/null 2>&1; then
    echo "QsuaFast: C++ compiler (g++/clang++) not found; cannot build QsuaFast." >&2
    exit 1
fi

detect_qt6_version() {
    local ver=""
    if command -v qmake6 >/dev/null 2>&1; then
        ver="$(qmake6 -query QT_VERSION 2>/dev/null || true)"
    elif [ -x /usr/lib/qt6/bin/qmake ]; then
        ver="$(/usr/lib/qt6/bin/qmake -query QT_VERSION 2>/dev/null || true)"
    fi
    if [ -z "$ver" ] && command -v pkg-config >/dev/null 2>&1; then
        ver="$(pkg-config --modversion Qt6Quick 2>/dev/null || true)"
    fi
    printf '%s' "$ver"
}

has_qt6_quick() {
    if command -v pkg-config >/dev/null 2>&1 && pkg-config --exists Qt6Quick 2>/dev/null; then
        return 0
    fi
    for p in \
        /usr/lib/cmake/Qt6Quick/Qt6QuickConfig.cmake \
        /usr/lib64/cmake/Qt6Quick/Qt6QuickConfig.cmake \
        /usr/lib/x86_64-linux-gnu/cmake/Qt6Quick/Qt6QuickConfig.cmake \
        /usr/lib/aarch64-linux-gnu/cmake/Qt6Quick/Qt6QuickConfig.cmake; do
        [ -f "$p" ] && return 0
    done
    return 1
}

if ! has_qt6_quick; then
    echo "QsuaFast: Qt6Quick development headers/CMake files not found." >&2
    exit 1
fi

if [ ! -f "$SRC_DIR/CMakeLists.txt" ]; then
    echo "QsuaFast: source directory not found at $SRC_DIR" >&2
    exit 1
fi

GENERATOR=()
if command -v ninja >/dev/null 2>&1; then
    GENERATOR=(-G Ninja)
fi

cmake -S "$SRC_DIR" -B "$BUILD_DIR" "${GENERATOR[@]}" \
    -DCMAKE_BUILD_TYPE=Release

cmake --build "$BUILD_DIR" --parallel

mkdir -p "$OUT_DIR"
rm -f "$OUT_DIR"/libQsuaFast*.so* "$OUT_DIR"/qmldir "$OUT_DIR"/*.qmltypes "$OUT_DIR/.qt-version"

cp -a "$BUILD_DIR/QsuaFast/qmldir" "$OUT_DIR/"
cp -a "$BUILD_DIR/QsuaFast"/libQsuaFast*.so* "$OUT_DIR/"
if ls "$BUILD_DIR/QsuaFast"/*.qmltypes >/dev/null 2>&1; then
    cp -a "$BUILD_DIR/QsuaFast"/*.qmltypes "$OUT_DIR/"
fi

QT_VER="$(detect_qt6_version)"
if [ -n "$QT_VER" ]; then
    printf '%s\n' "$QT_VER" > "$OUT_DIR/.qt-version"
fi

echo "Installed QsuaFast plugin to: $OUT_DIR (Qt ${QT_VER:-unknown})"
ls -la "$OUT_DIR"
