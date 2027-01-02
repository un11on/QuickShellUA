#!/usr/bin/env bash
# Obriy one-line installer bootstrap.
#
# Usage:
#   curl -fsSL https://raw.githubusercontent.com/un11on/Obriy/main/install/get.sh | bash
#   curl -fsSL .../install/get.sh | bash -s -- --branch main --no-deps
#   curl -fsSL .../install/get.sh | bash -s -- --version latest --no-deps
#   curl -fsSL .../install/get.sh | bash -s -- --version v3.0.0 --no-deps
#   curl -fsSL .../install/get.sh | OBRIY_VERSION=v3.0.0 bash
#
# By default, downloads the latest `main` branch snapshot so users always get
# current defaults, themes, wallpapers, and keybinds. Passing --version TAG
# (or --version latest) switches to fail-closed SHA-256 verified GitHub
# release archives. All other options are forwarded verbatim to install.sh.
set -euo pipefail
export LC_ALL=C

REPO="${OBRIY_REPO:-un11on/Obriy}"
BRANCH="${OBRIY_BRANCH:-main}"
VERSION="${OBRIY_VERSION:-${QSUA_VERSION:-}}"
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
Usage: install/get.sh [--branch BRANCH] [--version TAG|latest] [install.sh options...]

Downloads Obriy from GitHub and runs install.sh.

By default, installs from the latest `main` branch archive so you always
receive the current defaults, wallpaper, and keybinds. When --version is
provided, downloads the release archive and verifies its SHA-256 checksum
fail-closed before running install.sh.

Options:
  --branch BRANCH         Install from a Git branch (default: main).
  --version TAG|latest    Pin a release tag (e.g. v3.0.0, 3.0.0, or latest)
                          with fail-closed SHA-256 verification.
  -h, --help              Show this help.

Any other argument is forwarded to install.sh (e.g. --no-deps, --dry-run,
--target DIR, --yes).
EOF
}

while [ $# -gt 0 ]; do
    case "$1" in
        --branch)
            [ $# -ge 2 ] || die "--branch needs a value (e.g. main)"
            BRANCH=$2
            shift 2
            ;;
        --branch=*)
            BRANCH=${1#*=}
            shift
            ;;
        --version)
            [ $# -ge 2 ] || die "--version needs a value (e.g. latest or v3.0.0)"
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

if [ -n "$BRANCH" ] && [[ ! "$BRANCH" =~ ^[0-9A-Za-z._/-]+$ || "$BRANCH" == *".."* || "$BRANCH" == /* ]]; then
    die "Invalid branch name: $BRANCH"
fi

if [ -n "$VERSION" ] && [ "$VERSION" != "latest" ]; then
    case "$VERSION" in
        v*) ;;
        *) VERSION="v$VERSION" ;;
    esac
    if [[ ! "$VERSION" =~ ^v[0-9A-Za-z._-]+$ ]]; then
        die "Invalid version/tag: $VERSION"
    fi
fi

for cmd in curl sha256sum tar awk sed grep mktemp find; do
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

WORK_DIR=$(mktemp -d "${TMPDIR:-/tmp}/obriy-get.XXXXXX")

find_extracted_src_dir() {
    local base=$1 candidate=""
    shift
    for candidate in "$@"; do
        if [ -f "$base/$candidate/install.sh" ]; then
            printf '%s\n' "$base/$candidate"
            return 0
        fi
    done
    local found=""
    found=$(find "$base" -mindepth 2 -maxdepth 2 -name 'install.sh' -type f -print 2>/dev/null | head -n1 || true)
    if [ -n "$found" ]; then
        dirname -- "$found"
        return 0
    fi
    return 1
}

src_dir=""

if [ -z "$VERSION" ]; then
    archive_url="https://github.com/${REPO}/archive/refs/heads/${BRANCH}.tar.gz"
    archive_path="$WORK_DIR/obriy-${BRANCH//\//-}.tar.gz"

    say "Obriy installer bootstrap (branch: ${BRANCH})"
    say "Downloading latest ${BRANCH} archive from ${REPO}..."
    curl_fetch 180 "$archive_path" "$archive_url" \
        || die "Failed to download ${archive_url}."

    tar -xzf "$archive_path" -C "$WORK_DIR" \
        || die "Failed to extract ${archive_path}."

    src_dir=$(find_extracted_src_dir "$WORK_DIR" "Obriy-${BRANCH}" "QuickShellUA-${BRANCH}") \
        || die "Downloaded archive does not contain install.sh."
else
    if [ "$VERSION" = "latest" ]; then
        say "Resolving latest Obriy release..."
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

    say "Obriy installer bootstrap for ${VERSION}"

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

    src_dir=$(find_extracted_src_dir "$WORK_DIR" "Obriy-${ver}" "QuickShellUA-${ver}") \
        || die "Verified archive does not contain install.sh."
fi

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
    say "Running install.sh with arguments: ${INSTALL_ARGS[*]}"
fi
run_install
