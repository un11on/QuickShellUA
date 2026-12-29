#!/usr/bin/env bash
# QuickShellUA one-line installer bootstrap (fail-closed source archive check).
#
# Usage:
#   curl -fsSL https://raw.githubusercontent.com/un11on/QuickShellUA/main/install/get.sh | bash
#   curl -fsSL .../install/get.sh | bash -s -- --version v2.1.0 --no-deps
#   curl -fsSL .../install/get.sh | QSUA_VERSION=v2.1.0 bash
#
# All options except --version are forwarded verbatim to install.sh.
set -euo pipefail
export LC_ALL=C

REPO="un11on/QuickShellUA"
VERSION="${QSUA_VERSION:-}"
INSTALL_ARGS=()

say() { printf '==> %s\n' "$*"; }
die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }

curl_fetch() {
    local max_time=$1 out=$2 url=$3
    shift 3
    curl -fsSL --connect-timeout 10 --max-time "$max_time" \
        --retry 3 --speed-limit 1024 --speed-time 30 \
        "$@" -o "$out" "$url"
}

usage() {
    cat <<'EOF'
Usage: install/get.sh [--version TAG] [install.sh options...]

Downloads the QuickShellUA source release archive, verifies its SHA-256
checksum fail-closed, and runs install.sh from the verified archive.

Options:
  --version TAG|VERSION   Pin a release tag (e.g. v2.1.0 or 2.1.0).
                          Defaults to QSUA_VERSION or the latest GitHub release.
  -h, --help              Show this help.

Any other argument is forwarded to install.sh (e.g. --no-deps, --dry-run,
--target DIR, --yes).
EOF
}

while [ $# -gt 0 ]; do
    case "$1" in
        --version)
            [ $# -ge 2 ] || die "--version needs a value (e.g. v2.1.0)"
            VERSION=$2
            shift 2
            ;;
        --version=*)
            VERSION=${1#*=}
            shift
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            INSTALL_ARGS+=("$1")
            shift
            ;;
    esac
done

if [ -n "$VERSION" ]; then
    case "$VERSION" in
        v*) ;;
        *) VERSION="v$VERSION" ;;
    esac
fi

if [ -n "$VERSION" ] && [[ ! "$VERSION" =~ ^v[0-9A-Za-z._-]+$ ]]; then
    die "Invalid version/tag: $VERSION"
fi

for cmd in curl sha256sum tar awk sed grep mktemp; do
    command -v "$cmd" >/dev/null 2>&1 || die "Required command not found: $cmd"
done
command -v gzip >/dev/null 2>&1 || die "Required command not found: gzip"

WORK_DIR=""
cleanup() {
    if [ -n "$WORK_DIR" ] && [ -d "$WORK_DIR" ]; then
        rm -rf -- "$WORK_DIR"
    fi
}
trap cleanup EXIT INT TERM

WORK_DIR=$(mktemp -d "${TMPDIR:-/tmp}/quickshellua-get.XXXXXX")

if [ -z "$VERSION" ]; then
    say "Resolving latest QuickShellUA release..."
    api_url="https://api.github.com/repos/${REPO}/releases/latest"
    api_json=""
    api_json=$(curl -fsSL --connect-timeout 10 --max-time 30 \
        --retry 3 --speed-limit 1024 --speed-time 30 \
        -H 'Accept: application/vnd.github+json' "$api_url") \
        || die "Could not query GitHub Releases API: $api_url"
    VERSION=$(printf '%s\n' "$api_json" \
        | sed -n 's/.*"tag_name"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' \
        | head -n1)
    [ -n "$VERSION" ] || die "Could not resolve the latest release tag from GitHub API."
    [[ "$VERSION" =~ ^v[0-9A-Za-z._-]+$ ]] || die "Unexpected release tag from GitHub API: $VERSION"
fi

ver="${VERSION#v}"
archive_name="quickshellua-${VERSION}.tar.gz"
archive_path="$WORK_DIR/$archive_name"
base_url="https://github.com/${REPO}/releases/download/${VERSION}"

say "QuickShellUA installer bootstrap for ${VERSION}"

manifest_path="$WORK_DIR/manifest.json"
expected_sha=""

# Prefer manifest.json (structured metadata); fall back to SHA256SUMS.txt.
if curl_fetch 30 "$manifest_path" "$base_url/manifest.json" 2>/dev/null; then
    manifest_source_json=""
    if command -v python3 >/dev/null 2>&1; then
        manifest_source_json=$(python3 - "$manifest_path" "$archive_name" <<'PYEOF' 2>/dev/null || true
import json, re, sys
try:
    with open(sys.argv[1], "r", encoding="utf-8") as fh:
        data = json.load(fh)
    src = data.get("source") or {}
    name = str(src.get("file") or "")
    sha = str(src.get("sha256") or "").strip().lower()
    if name != sys.argv[2] or not re.fullmatch(r"[0-9a-f]{64}", sha):
        raise ValueError("invalid source manifest entry")
    print(f"{name}|{sha}")
except Exception:
    pass
PYEOF
)
    elif command -v jq >/dev/null 2>&1; then
        manifest_source_json=$(jq -r --arg f "$archive_name" '
            (.source // {}) as $s
            | if (($s.file // "") == $f and (($s.sha256 // "") | test("^[0-9a-fA-F]{64}$")))
              then ($s.file + "|" + (($s.sha256 | ascii_downcase)))
              else empty end
        ' "$manifest_path" 2>/dev/null || true)
    else
        # Pure shell fallback for the compact single-line source object emitted
        # by the release workflow.
        compact=$(tr -d '\r\n' < "$manifest_path")
        source_obj=$(printf '%s' "$compact" \
            | sed -n 's/.*"source"[[:space:]]*:[[:space:]]*{\([^}]*\)}.*/\1/p' \
            | head -n1)
        src_file=$(printf '%s' "$source_obj" \
            | sed -n 's/.*"file"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' \
            | head -n1)
        src_sha=$(printf '%s' "$source_obj" \
            | sed -n 's/.*"sha256"[[:space:]]*:[[:space:]]*"\([0-9a-fA-F]\{64\}\)".*/\1/p' \
            | head -n1 \
            | tr 'A-F' 'a-f')
        if [ "$src_file" = "$archive_name" ] && [ -n "$src_sha" ]; then
            manifest_source_json="${src_file}|${src_sha}"
        fi
    fi
    if [ -n "$manifest_source_json" ]; then
        IFS='|' read -r manifest_file manifest_sha <<< "$manifest_source_json"
        if [ "$manifest_file" = "$archive_name" ] && [[ "$manifest_sha" =~ ^[0-9a-f]{64}$ ]]; then
            expected_sha="$manifest_sha"
        fi
    fi
    if [ -z "$expected_sha" ]; then
        say "manifest.json did not contain a valid source SHA-256; trying SHA256SUMS.txt..." >&2
    fi
else
    say "manifest.json unavailable; trying SHA256SUMS.txt..." >&2
fi

if [ -z "$expected_sha" ]; then
    sums_path="$WORK_DIR/SHA256SUMS.txt"
    if curl_fetch 30 "$sums_path" "$base_url/SHA256SUMS.txt" 2>/dev/null; then
        expected_sha=$(awk -v f="$archive_name" '
            $2 == f || $2 == ("*" f) { print tolower($1); exit }
        ' "$sums_path")
    fi
fi

if [[ ! "$expected_sha" =~ ^[0-9a-f]{64}$ ]]; then
    die "Fail-closed: no valid SHA-256 for ${archive_name} in manifest.json or SHA256SUMS.txt for ${VERSION}."
fi

say "Downloading ${archive_name}..."
curl_fetch 180 "$archive_path" "$base_url/$archive_name" \
    || die "Failed to download ${archive_name} for ${VERSION}."

actual_sha=$(sha256sum -- "$archive_path" | awk '{print $1}')
if [ "$actual_sha" != "$expected_sha" ]; then
    die "Fail-closed: SHA-256 mismatch for ${archive_name} (expected ${expected_sha}, got ${actual_sha})."
fi
say "SHA-256 verified (${actual_sha})."

tar -xzf "$archive_path" -C "$WORK_DIR" \
    || die "Failed to extract ${archive_name}."

src_dir="$WORK_DIR/QuickShellUA-${ver}"
[ -f "$src_dir/install.sh" ] \
    || die "Verified archive does not contain QuickShellUA-${ver}/install.sh."

run_install() {
    local non_interactive=0 arg=""
    for arg in "${INSTALL_ARGS[@]}"; do
        case "$arg" in
            -y|--yes|--dry-run) non_interactive=1 ;;
        esac
    done

    if [ "$non_interactive" -eq 0 ] && [ ! -t 0 ] && [ -r /dev/tty ] && ( : </dev/tty ) 2>/dev/null; then
        # Reopen the controlling terminal for interactive install.sh prompts
        # when this bootstrap was started from a pipe (curl ... | bash).
        (
            trap - EXIT INT TERM
            cd -- "$src_dir"
            exec bash ./install.sh "${INSTALL_ARGS[@]}" </dev/tty
        )
    else
        (
            cd -- "$src_dir"
            bash ./install.sh "${INSTALL_ARGS[@]}"
        )
    fi
}

if [ "${#INSTALL_ARGS[@]}" -gt 0 ]; then
    say "Running verified install.sh with arguments: ${INSTALL_ARGS[*]}"
fi
run_install
