#!/usr/bin/env bash
# QuickShellUA built-in updater & rollback helper (fail-closed SHA-256).
# Preserves user settings.json, widgets.json, ai_secrets.json, palette.json.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SHELL_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
REPO="${OBRIY_REPO:-${QSUA_REPO:-un11on/Obriy}}"

# Return 0 strictly when semver $1 > semver $2 (numeric major.minor.patch comparison).
semver_gt() {
    local a="${1#v}" b="${2#v}"
    a="${a%%[-+]*}"
    b="${b%%[-+]*}"
    [[ -n "$a" && -n "$b" ]] || return 1
    awk -v va="$a" -v vb="$b" '
        BEGIN {
            na = split(va, pa, ".")
            nb = split(vb, pb, ".")
            n = (na > nb) ? na : nb
            for (i = 1; i <= n; i++) {
                xa = (i <= na && pa[i] ~ /^[0-9]+$/) ? (pa[i] + 0) : 0
                xb = (i <= nb && pb[i] ~ /^[0-9]+$/) ? (pb[i] + 0) : 0
                if (xa > xb) exit 0
                if (xa < xb) exit 1
            }
            exit 1
        }
    '
}

json_escape() {
    local s="${1:-}"
    s="${s//\\/\\\\}"
    s="${s//\"/\\\"}"
    s="${s//$'\n'/ }"
    s="${s//$'\r'/}"
    s="${s//$'\t'/ }"
    printf '%s' "$s"
}

read_version_file() {
    local f="$1"
    if [[ -f "$f" ]]; then
        head -n 1 "$f" | tr -d '[:space:]' | sed 's/^v//'
    else
        printf ''
    fi
}

has_previous_snapshot() {
    [[ -f "${SHELL_DIR}/.previous/shell.qml" ]]
}

curl_fetch() {
    local url="$1"
    local out="$2"
    curl -fsSL \
        --connect-timeout 10 \
        --max-time 120 \
        --retry 3 \
        --retry-delay 1 \
        --speed-limit 1024 \
        --speed-time 30 \
        -H "User-Agent: QuickShellUA-SelfUpdater" \
        "$url" -o "$out"
}

parse_manifest_field() {
    local manifest_file="$1"
    local expr="$2"
    python3 - "$manifest_file" "$expr" <<'PY'
import json, sys
path, expr = sys.argv[1], sys.argv[2]
with open(path, "r", encoding="utf-8") as f:
    data = json.load(f)
cur = data
for part in expr.split("."):
    if isinstance(cur, dict) and part in cur:
        cur = cur[part]
    else:
        cur = ""
        break
if cur is None or isinstance(cur, (dict, list)):
    print("")
else:
    print(str(cur).strip())
PY
}

verify_sha256_fail_closed() {
    local file_path="$1"
    local expected="$2"
    local label="$3"

    expected="$(printf '%s' "$expected" | tr '[:upper:]' '[:lower:]' | tr -d '[:space:]')"
    if [[ ! "$expected" =~ ^[0-9a-f]{64}$ ]]; then
        printf 'ERROR|invalid_manifest|Invalid SHA-256 digest in manifest.json for %s\n' "$label"
        return 1
    fi
    if [[ ! -f "$file_path" ]]; then
        printf 'ERROR|missing_file|Downloaded file missing for %s\n' "$label"
        return 1
    fi
    local actual=""
    if command -v sha256sum >/dev/null 2>&1; then
        actual="$(sha256sum "$file_path" | awk '{print tolower($1)}')"
    elif command -v shasum >/dev/null 2>&1; then
        actual="$(shasum -a 256 "$file_path" | awk '{print tolower($1)}')"
    else
        printf 'ERROR|no_sha256_tool|sha256sum is required for verified updates\n'
        return 1
    fi
    if [[ "$actual" != "$expected" ]]; then
        printf 'ERROR|sha256_mismatch|SHA-256 mismatch for %s (expected %s, got %s)\n' \
            "$label" "${expected:0:12}..." "${actual:0:12}..."
        return 1
    fi
    return 0
}

validate_asset_filename() {
    local name="$1"
    [[ -n "$name" && "$name" =~ ^[A-Za-z0-9._-]+$ && "$name" != ".." && "$name" != "." ]]
}

cmd_status() {
    local cur_ver prev_ver="false" has_prev="false"
    cur_ver="$(read_version_file "${SHELL_DIR}/VERSION")"
    if has_previous_snapshot; then
        has_prev="true"
        prev_ver="$(read_version_file "${SHELL_DIR}/.previous/VERSION")"
    else
        prev_ver=""
    fi
    printf '{"ok":true,"currentVersion":"%s","hasPrevious":%s,"previousVersion":"%s"}\n' \
        "$(json_escape "$cur_ver")" "$has_prev" "$(json_escape "$prev_ver")"
}

cmd_check() {
    local cur_ver prev_ver="" has_prev="false"
    cur_ver="$(read_version_file "${SHELL_DIR}/VERSION")"
    if has_previous_snapshot; then
        has_prev="true"
        prev_ver="$(read_version_file "${SHELL_DIR}/.previous/VERSION")"
    fi

    local tmp_dir
    tmp_dir="$(mktemp -d "${TMPDIR:-/tmp}/qsua-check.XXXXXX")"
    trap 'rm -rf "${tmp_dir:-}"' RETURN

    local manifest_url="${QSUA_MANIFEST_URL:-https://github.com/${REPO}/releases/latest/download/manifest.json}"
    local manifest_path="${tmp_dir}/manifest.json"

    if curl -fsSL --connect-timeout 8 --max-time 15 --retry 1 \
        -H "User-Agent: QuickShellUA-SelfUpdater" \
        "$manifest_url" -o "$manifest_path" 2>/dev/null; then
        local ver tag src_file src_sha release_url
        ver="$(parse_manifest_field "$manifest_path" "version" 2>/dev/null || true)"
        ver="${ver#v}"
        tag="$(parse_manifest_field "$manifest_path" "tag" 2>/dev/null || true)"
        src_file="$(parse_manifest_field "$manifest_path" "source.file" 2>/dev/null || true)"
        src_sha="$(parse_manifest_field "$manifest_path" "source.sha256" 2>/dev/null || true)"

        if [[ -z "$tag" && -n "$ver" ]]; then
            tag="v${ver}"
        fi
        release_url="https://github.com/${REPO}/releases/tag/${tag}"

        local has_manifest="false"
        if [[ -n "$ver" && "$src_sha" =~ ^[0-9a-fA-F]{64}$ ]] && validate_asset_filename "$src_file"; then
            has_manifest="true"
        fi

        if [[ -n "$ver" ]]; then
            local upd_avail="false"
            if [[ -z "$cur_ver" ]] || semver_gt "$ver" "$cur_ver"; then
                upd_avail="true"
            fi
            printf '{"ok":true,"version":"%s","tag":"%s","releaseUrl":"%s","hasManifest":%s,"updateAvailable":%s,"currentVersion":"%s","hasPrevious":%s,"previousVersion":"%s"}\n' \
                "$(json_escape "$ver")" \
                "$(json_escape "$tag")" \
                "$(json_escape "$release_url")" \
                "$has_manifest" \
                "$upd_avail" \
                "$(json_escape "$cur_ver")" \
                "$has_prev" \
                "$(json_escape "$prev_ver")"
            return 0
        fi
    fi

    # Fallback to GitHub Releases API if latest release has no manifest.json
    local api_url="https://api.github.com/repos/${REPO}/releases/latest"
    local api_path="${tmp_dir}/release.json"
    if curl -fsSL --connect-timeout 8 --max-time 15 \
        -H "Accept: application/vnd.github+json" \
        -H "User-Agent: QuickShellUA-SelfUpdater" \
        "$api_url" -o "$api_path" 2>/dev/null; then
        local tag ver html_url
        tag="$(parse_manifest_field "$api_path" "tag_name" 2>/dev/null || true)"
        ver="${tag#v}"
        html_url="$(parse_manifest_field "$api_path" "html_url" 2>/dev/null || true)"
        if [[ -n "$ver" ]]; then
            local upd_avail_api="false"
            if [[ -z "$cur_ver" ]] || semver_gt "$ver" "$cur_ver"; then
                upd_avail_api="true"
            fi
            printf '{"ok":true,"version":"%s","tag":"%s","releaseUrl":"%s","hasManifest":false,"updateAvailable":%s,"currentVersion":"%s","hasPrevious":%s,"previousVersion":"%s"}\n' \
                "$(json_escape "$ver")" \
                "$(json_escape "$tag")" \
                "$(json_escape "$html_url")" \
                "$upd_avail_api" \
                "$(json_escape "$cur_ver")" \
                "$has_prev" \
                "$(json_escape "$prev_ver")"
            return 0
        fi
    fi

    printf '{"ok":false,"error":"network","currentVersion":"%s","hasPrevious":%s,"previousVersion":"%s"}\n' \
        "$(json_escape "$cur_ver")" "$has_prev" "$(json_escape "$prev_ver")"
    return 0
}

snapshot_current_to_previous() {
    local snap_tmp="${SHELL_DIR}/.previous.tmp.$$"
    rm -rf "$snap_tmp"
    mkdir -p "$snap_tmp"

    for item in shell.qml VERSION .quickshellua-manifest; do
        if [[ -f "${SHELL_DIR}/${item}" ]]; then
            cp -a "${SHELL_DIR}/${item}" "${snap_tmp}/${item}"
        fi
    done

    for dir in components scripts shaders docs assets bin; do
        if [[ -d "${SHELL_DIR}/${dir}" ]]; then
            cp -a "${SHELL_DIR}/${dir}" "${snap_tmp}/${dir}"
        fi
    done

    if [[ -d "${SHELL_DIR}/plugins/QsuaFast" ]]; then
        mkdir -p "${snap_tmp}/plugins"
        cp -a "${SHELL_DIR}/plugins/QsuaFast" "${snap_tmp}/plugins/QsuaFast"
    fi

    rm -rf "${SHELL_DIR}/.previous"
    mv "$snap_tmp" "${SHELL_DIR}/.previous"
}

swap_directory_safely() {
    local src_dir="$1"
    local dst_dir="$2"
    local tmp_new="${dst_dir}.new.$$"
    local tmp_old="${dst_dir}.old.$$"

    rm -rf "$tmp_new" "$tmp_old"
    cp -a "$src_dir" "$tmp_new"
    if [[ -d "$dst_dir" ]]; then
        mv "$dst_dir" "$tmp_old"
    fi
    mv "$tmp_new" "$dst_dir"
    rm -rf "$tmp_old"
}

restart_daemon_if_running() {
    if [[ -x "${SHELL_DIR}/bin/qsua" ]] && pgrep -x qsua >/dev/null 2>&1; then
        pkill -x qsua >/dev/null 2>&1 || true
        sleep 0.15
        nohup "${SHELL_DIR}/bin/qsua" daemon >/dev/null 2>&1 &
    fi
}

cmd_update() {
    local requested_tag="" force_update=0
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --force|-f)
                force_update=1
                shift
                ;;
            *)
                requested_tag="$1"
                shift
                ;;
        esac
    done
    local tmp_dir
    tmp_dir="$(mktemp -d "${TMPDIR:-/tmp}/qsua-update.XXXXXX")"
    trap 'rm -rf "${tmp_dir:-}"' EXIT

    local base_dl_url manifest_url
    if [[ -n "${QSUA_BASE_DOWNLOAD_URL:-}" ]]; then
        base_dl_url="${QSUA_BASE_DOWNLOAD_URL%/}"
        manifest_url="${QSUA_MANIFEST_URL:-${base_dl_url}/manifest.json}"
    elif [[ -n "$requested_tag" ]]; then
        if [[ ! "$requested_tag" =~ ^v?[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
            printf 'ERROR|invalid_tag|Invalid release tag format\n'
            exit 1
        fi
        [[ "$requested_tag" == v* ]] || requested_tag="v${requested_tag}"
        base_dl_url="https://github.com/${REPO}/releases/download/${requested_tag}"
        manifest_url="${base_dl_url}/manifest.json"
    else
        base_dl_url="https://github.com/${REPO}/releases/latest/download"
        manifest_url="${QSUA_MANIFEST_URL:-${base_dl_url}/manifest.json}"
    fi

    printf 'STAGE|downloading|0.12|manifest.json\n'
    local manifest_path="${tmp_dir}/manifest.json"
    if ! curl_fetch "$manifest_url" "$manifest_path"; then
        printf 'ERROR|download_failed|Failed to download manifest.json\n'
        exit 1
    fi

    local ver tag src_file src_sha bin_file="" bin_sha="" arch asset_key=""
    arch="$(uname -m 2>/dev/null || printf 'unknown')"
    case "$arch" in
        x86_64) asset_key="x86_64-linux-gnu" ;;
        aarch64|arm64) asset_key="aarch64-linux-gnu" ;;
        *) asset_key="" ;;
    esac

    ver="$(parse_manifest_field "$manifest_path" "version" 2>/dev/null || true)"
    ver="${ver#v}"
    tag="$(parse_manifest_field "$manifest_path" "tag" 2>/dev/null || true)"
    [[ -n "$tag" ]] || tag="v${ver}"
    src_file="$(parse_manifest_field "$manifest_path" "source.file" 2>/dev/null || true)"
    src_sha="$(parse_manifest_field "$manifest_path" "source.sha256" 2>/dev/null || true)"
    if [[ -n "$asset_key" ]]; then
        bin_file="$(parse_manifest_field "$manifest_path" "assets.${asset_key}.file" 2>/dev/null || true)"
        bin_sha="$(parse_manifest_field "$manifest_path" "assets.${asset_key}.sha256" 2>/dev/null || true)"
    fi

    if [[ -z "$ver" ]] || ! validate_asset_filename "$src_file"; then
        printf 'ERROR|invalid_manifest|Malformed manifest.json metadata\n'
        exit 1
    fi

    local cur_ver_installed=""
    cur_ver_installed="$(read_version_file "${SHELL_DIR}/VERSION")"
    if [[ "$force_update" -eq 0 && -n "$cur_ver_installed" ]] && ! semver_gt "$ver" "$cur_ver_installed"; then
        printf 'ERROR|up_to_date_or_older|Release v%s is not newer than installed v%s (pass --force to override)\n' "$ver" "$cur_ver_installed"
        exit 1
    fi

    if [[ -z "${QSUA_BASE_DOWNLOAD_URL:-}" && -n "$tag" ]]; then
        base_dl_url="https://github.com/${REPO}/releases/download/${tag}"
    fi

    printf 'STAGE|downloading|0.32|%s\n' "$src_file"
    local src_archive="${tmp_dir}/${src_file}"
    if ! curl_fetch "${base_dl_url}/${src_file}" "$src_archive"; then
        printf 'ERROR|download_failed|Failed to download release archive %s\n' "$src_file"
        exit 1
    fi

    local have_prebuilt="false" bin_path="${tmp_dir}/qsua.bin"
    if [[ -n "$asset_key" && -n "$bin_file" && "$bin_sha" =~ ^[0-9a-fA-F]{64}$ ]] && validate_asset_filename "$bin_file"; then
        printf 'STAGE|downloading|0.48|%s\n' "$bin_file"
        if curl_fetch "${base_dl_url}/${bin_file}" "$bin_path"; then
            have_prebuilt="true"
        else
            printf 'ERROR|download_failed|Failed to download binary %s\n' "$bin_file"
            exit 1
        fi
    fi

    printf 'STAGE|verifying|0.60|SHA-256\n'
    verify_sha256_fail_closed "$src_archive" "$src_sha" "$src_file"
    if [[ "$have_prebuilt" == "true" ]]; then
        verify_sha256_fail_closed "$bin_path" "$bin_sha" "$bin_file"
        chmod +x "$bin_path"
        if ! "$bin_path" --version >/dev/null 2>&1; then
            have_prebuilt="false"
        fi
    fi

    local extract_dir="${tmp_dir}/extracted"
    mkdir -p "$extract_dir"
    if ! tar -xzf "$src_archive" -C "$extract_dir"; then
        printf 'ERROR|extract_failed|Failed to unpack verified source archive\n'
        exit 1
    fi

    local src_root="$extract_dir"
    if [[ ! -f "${src_root}/shell.qml" ]]; then
        local first_sub
        first_sub="$(find "$extract_dir" -mindepth 1 -maxdepth 1 -type d | head -n 1 || true)"
        if [[ -n "$first_sub" && -f "${first_sub}/shell.qml" ]]; then
            src_root="$first_sub"
        fi
    fi

    if [[ ! -f "${src_root}/shell.qml" || ! -d "${src_root}/components" ]]; then
        printf 'ERROR|invalid_archive|Archive does not contain expected QuickShellUA layout\n'
        exit 1
    fi

    # Build qsua from verified source if prebuilt binary was unavailable/incompatible
    if [[ "$have_prebuilt" != "true" ]]; then
        if command -v cargo >/dev/null 2>&1 && [[ -f "${src_root}/native/Cargo.toml" ]]; then
            printf 'STAGE|installing|0.70|cargo build\n'
            if (cd "${src_root}/native" && cargo build --release -p qsua >/dev/null 2>&1) \
                && [[ -x "${src_root}/native/target/release/qsua" ]]; then
                cp "${src_root}/native/target/release/qsua" "$bin_path"
                chmod +x "$bin_path"
                have_prebuilt="true"
            else
                printf 'ERROR|build_failed|Unable to build qsua binary locally\n'
                exit 1
            fi
        elif [[ ! -x "${SHELL_DIR}/bin/qsua" ]]; then
            printf 'ERROR|no_binary|No compatible prebuilt qsua binary and cargo is not installed\n'
            exit 1
        fi
    fi

    local prev_ver
    prev_ver="$(read_version_file "${SHELL_DIR}/VERSION")"

    printf 'STAGE|installing|0.82|v%s\n' "$ver"
    snapshot_current_to_previous

    # Update runtime directories while strictly preserving settings.json, widgets.json, ai_secrets.json, palette.json
    swap_directory_safely "${src_root}/components" "${SHELL_DIR}/components"
    if [[ -d "${src_root}/scripts" ]]; then
        swap_directory_safely "${src_root}/scripts" "${SHELL_DIR}/scripts"
        chmod +x "${SHELL_DIR}/scripts/"*.sh "${SHELL_DIR}/scripts/"*.py 2>/dev/null || true
    fi
    if [[ -d "${src_root}/shaders" ]]; then
        swap_directory_safely "${src_root}/shaders" "${SHELL_DIR}/shaders"
    fi
    if [[ -d "${src_root}/docs" ]]; then
        swap_directory_safely "${src_root}/docs" "${SHELL_DIR}/docs"
    fi
    if [[ -d "${src_root}/assets" ]]; then
        swap_directory_safely "${src_root}/assets" "${SHELL_DIR}/assets"
    fi
    if [[ -d "${src_root}/native/qsua-fast" ]]; then
        mkdir -p "${SHELL_DIR}/native"
        swap_directory_safely "${src_root}/native/qsua-fast" "${SHELL_DIR}/native/qsua-fast"
    fi

    cp -a "${src_root}/shell.qml" "${SHELL_DIR}/shell.qml.new.$$"
    mv -f "${SHELL_DIR}/shell.qml.new.$$" "${SHELL_DIR}/shell.qml"

    if [[ -f "${src_root}/VERSION" ]]; then
        cp -a "${src_root}/VERSION" "${SHELL_DIR}/VERSION.new.$$"
        mv -f "${SHELL_DIR}/VERSION.new.$$" "${SHELL_DIR}/VERSION"
    else
        printf '%s\n' "$ver" > "${SHELL_DIR}/VERSION.new.$$"
        mv -f "${SHELL_DIR}/VERSION.new.$$" "${SHELL_DIR}/VERSION"
    fi

    if [[ -f "${src_root}/.quickshellua-manifest" ]]; then
        cp -a "${src_root}/.quickshellua-manifest" "${SHELL_DIR}/.quickshellua-manifest.new.$$"
        mv -f "${SHELL_DIR}/.quickshellua-manifest.new.$$" "${SHELL_DIR}/.quickshellua-manifest"
    fi

    if [[ "$have_prebuilt" == "true" ]]; then
        mkdir -p "${SHELL_DIR}/bin"
        cp "$bin_path" "${SHELL_DIR}/bin/qsua.new.$$"
        chmod +x "${SHELL_DIR}/bin/qsua.new.$$"
        mv -f "${SHELL_DIR}/bin/qsua.new.$$" "${SHELL_DIR}/bin/qsua"
    fi

    if [[ -x "${SHELL_DIR}/scripts/build_qsuafast.sh" ]]; then
        bash "${SHELL_DIR}/scripts/build_qsuafast.sh" >/dev/null 2>&1 || true
    fi

    restart_daemon_if_running

    printf 'STAGE|done|1.00|%s\n' "$ver"
    printf 'RESULT|{"ok":true,"action":"update","version":"%s","previousVersion":"%s","hasPrevious":true}\n' \
        "$(json_escape "$ver")" "$(json_escape "$prev_ver")"
}

cmd_rollback() {
    if ! has_previous_snapshot; then
        printf 'ERROR|no_previous|Previous version backup (.previous) not found\n'
        exit 1
    fi

    local prev_dir="${SHELL_DIR}/.previous"
    local restored_ver
    restored_ver="$(read_version_file "${prev_dir}/VERSION")"
    [[ -n "$restored_ver" ]] || restored_ver="previous"

    printf 'STAGE|installing|0.45|%s\n' "$restored_ver"

    if [[ -d "${prev_dir}/components" ]]; then
        swap_directory_safely "${prev_dir}/components" "${SHELL_DIR}/components"
    fi
    if [[ -d "${prev_dir}/scripts" ]]; then
        swap_directory_safely "${prev_dir}/scripts" "${SHELL_DIR}/scripts"
        chmod +x "${SHELL_DIR}/scripts/"*.sh "${SHELL_DIR}/scripts/"*.py 2>/dev/null || true
    fi
    if [[ -d "${prev_dir}/shaders" ]]; then
        swap_directory_safely "${prev_dir}/shaders" "${SHELL_DIR}/shaders"
    fi
    if [[ -d "${prev_dir}/docs" ]]; then
        swap_directory_safely "${prev_dir}/docs" "${SHELL_DIR}/docs"
    fi
    if [[ -d "${prev_dir}/assets" ]]; then
        swap_directory_safely "${prev_dir}/assets" "${SHELL_DIR}/assets"
    fi

    cp -a "${prev_dir}/shell.qml" "${SHELL_DIR}/shell.qml.new.$$"
    mv -f "${SHELL_DIR}/shell.qml.new.$$" "${SHELL_DIR}/shell.qml"

    if [[ -f "${prev_dir}/VERSION" ]]; then
        cp -a "${prev_dir}/VERSION" "${SHELL_DIR}/VERSION.new.$$"
        mv -f "${SHELL_DIR}/VERSION.new.$$" "${SHELL_DIR}/VERSION"
    fi

    if [[ -f "${prev_dir}/.quickshellua-manifest" ]]; then
        cp -a "${prev_dir}/.quickshellua-manifest" "${SHELL_DIR}/.quickshellua-manifest.new.$$"
        mv -f "${SHELL_DIR}/.quickshellua-manifest.new.$$" "${SHELL_DIR}/.quickshellua-manifest"
    fi

    if [[ -x "${prev_dir}/bin/qsua" ]]; then
        mkdir -p "${SHELL_DIR}/bin"
        cp "${prev_dir}/bin/qsua" "${SHELL_DIR}/bin/qsua.new.$$"
        chmod +x "${SHELL_DIR}/bin/qsua.new.$$"
        mv -f "${SHELL_DIR}/bin/qsua.new.$$" "${SHELL_DIR}/bin/qsua"
    fi

    if [[ -d "${prev_dir}/plugins/QsuaFast" ]]; then
        mkdir -p "${SHELL_DIR}/plugins"
        swap_directory_safely "${prev_dir}/plugins/QsuaFast" "${SHELL_DIR}/plugins/QsuaFast"
    fi

    rm -rf "$prev_dir"
    restart_daemon_if_running

    printf 'STAGE|done|1.00|%s\n' "$restored_ver"
    printf 'RESULT|{"ok":true,"action":"rollback","version":"%s","hasPrevious":false}\n' \
        "$(json_escape "$restored_ver")"
}

is_immutable_shell() {
    case "${QSUA_IMMUTABLE:-0}" in
        1|true|TRUE) return 0 ;;
    esac
    case "${SHELL_DIR}" in
        /nix/store/*|/usr/*) return 0 ;;
    esac
    return 1
}

case "${1:-status}" in
    status)
        if is_immutable_shell; then
            printf '{"ok":true,"immutable":true,"hasPrevious":false,"previousVersion":""}\n'
            exit 0
        fi
        cmd_status
        ;;
    check)
        cmd_check
        ;;
    update)
        if is_immutable_shell; then
            printf 'ERROR|immutable_package_use_system_manager_or_nix\n'
            exit 1
        fi
        shift || true
        cmd_update "$@"
        ;;
    rollback)
        if is_immutable_shell; then
            printf 'ERROR|immutable_package_use_system_manager_or_nix\n'
            exit 1
        fi
        cmd_rollback
        ;;
    restart)
        if [[ -x "${SHELL_DIR}/scripts/obriy-launch.sh" ]]; then
            exec "${SHELL_DIR}/scripts/obriy-launch.sh" --detach
        fi
        printf 'ERROR|launcher_missing|Missing scripts/obriy-launch.sh\n'
        exit 1
        ;;
    *)
        printf '{"ok":false,"error":"unknown_command"}\n'
        exit 1
        ;;
esac
