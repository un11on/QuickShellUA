#!/usr/bin/env bash
# Shared path-safety helpers for QuickShellUA install.sh and uninstall.sh.
# The caller must define die() before sourcing this file.

# Return 0 when child is equal to parent or is located beneath it,
# comparing whole path components rather than raw string prefixes.
qsua_path_within() {
    local child=$1 parent=$2
    [ "$child" = "$parent" ] && return 0
    [ "$parent" = "/" ] && return 0
    [ "${child#"$parent"/}" != "$child" ]
}

qsua_reject_dot_components() {
    local path=$1 label=${2:-Path} rest=$1 part
    while [ -n "$rest" ]; do
        case "$rest" in
            */*) part=${rest%%/*}; rest=${rest#*/} ;;
            *) part=$rest; rest="" ;;
        esac
        case "$part" in
            .|..) die "$label must not contain '.' or '..' components: $path" ;;
        esac
    done
}

# Validate HOME before any default path expands $HOME.
qsua_validate_home() {
    local home=${HOME:-}
    [ -n "$home" ] || die "HOME is not set."
    case "$home" in /*) ;; *) die "HOME must be an absolute path: $home" ;; esac
    case "$home" in *$'\n'*|*$'\r'*) die "HOME contains invalid control characters." ;; esac
    [ -d "$home" ] || die "HOME is not an existing directory: $home"
    HOME_CANON=$(realpath -e -- "$home") || die "Could not resolve HOME: $home"
    [ -d "$HOME_CANON" ] || die "HOME is not a directory: $HOME_CANON"
}

# Resolve an XDG base directory or its default to an absolute canonical path.
qsua_resolve_base_dir() {
    local value=$1 default=$2 label=$3 path canon
    if [ -n "$value" ]; then path=$value; else path=$default; fi
    case "$path" in /*) ;; *) die "$label must be an absolute path: $path" ;; esac
    case "$path" in *$'\n'*|*$'\r'*) die "$label contains invalid control characters." ;; esac
    qsua_reject_dot_components "$path" "$label"
    canon=$(realpath -m -- "$path") || die "Could not resolve $label: $path"
    case "$canon" in /*) ;; *) die "Could not resolve $label: $path" ;; esac
    printf '%s\n' "$canon"
}

qsua_init_xdg() {
    XDG_CONFIG_CANON=$(qsua_resolve_base_dir "${XDG_CONFIG_HOME:-}" "$HOME_CANON/.config" "XDG_CONFIG_HOME")
    XDG_DATA_CANON=$(qsua_resolve_base_dir "${XDG_DATA_HOME:-}" "$HOME_CANON/.local/share" "XDG_DATA_HOME")
    XDG_STATE_CANON=$(qsua_resolve_base_dir "${XDG_STATE_HOME:-}" "$HOME_CANON/.local/state" "XDG_STATE_HOME")
    XDG_CACHE_CANON=$(qsua_resolve_base_dir "${XDG_CACHE_HOME:-}" "$HOME_CANON/.cache" "XDG_CACHE_HOME")
}

qsua_resolve_state_base() {
    local canon
    canon=$(realpath -m -- "$XDG_STATE_CANON/quickshellua/backups") || die "Could not resolve backup directory."
    case "$canon" in /*) ;; *) die "Could not resolve backup directory." ;; esac
    printf '%s\n' "$canon"
}

# Canonicalize a user-supplied path. Rejects relative paths, dot components,
# final-component symlinks (including dangling ones), and trailing slashes are
# stripped. Symlinked parent directories are resolved via realpath -m.
qsua_canonicalize_path() {
    local raw=$1 label=${2:-Path} canon
    # shellcheck disable=SC2088 # literal "~/" prefix match, not home expansion
    case "$raw" in
        "~") raw=$HOME_CANON ;;
        "~/"*) raw="$HOME_CANON/${raw#\~/}" ;;
        "~"*) die "$label must not use another user's home: $raw" ;;
    esac
    [ -n "$raw" ] || die "$label must not be empty."
    case "$raw" in /*) ;; *) die "$label must be an absolute path: $raw" ;; esac
    case "$raw" in *$'\n'*|*$'\r'*) die "$label contains invalid control characters: $raw" ;; esac
    while [ "$raw" != "/" ] && [ "${raw%/}" != "$raw" ]; do raw="${raw%/}"; done
    qsua_reject_dot_components "$raw" "$label"
    [ ! -L "$raw" ] || die "$label must not be a symlink: $raw"
    canon=$(realpath -m -- "$raw") || die "Could not resolve $label: $raw"
    case "$canon" in /*) ;; *) die "Could not resolve $label: $raw" ;; esac
    qsua_reject_dot_components "$canon" "$label"
    [ ! -L "$canon" ] || die "$label must not be a symlink: $canon"
    printf '%s\n' "$canon"
}

# Reject targets that equal or are ancestors of protected HOME/XDG paths, or
# that overlap the source tree or backup directory in either direction.
qsua_validate_target_safety() {
    local target=$1 src=$2 state=$3 p canon
    [ "$target" != "/" ] || die "Unsafe target: /"
    local protected=(
        "$HOME_CANON"
        "$XDG_CONFIG_CANON"
        "$XDG_DATA_CANON"
        "$XDG_STATE_CANON"
        "$XDG_CACHE_CANON"
    )
    local defaults=(
        "$HOME_CANON/.config"
        "$HOME_CANON/.local"
        "$HOME_CANON/.local/share"
        "$HOME_CANON/.local/state"
        "$HOME_CANON/.cache"
    )
    for p in "${defaults[@]}"; do
        canon=$(realpath -m -- "$p") || die "Could not resolve protected path: $p"
        protected+=("$canon")
    done
    for p in "${protected[@]}"; do
        if qsua_path_within "$p" "$target"; then
            die "Unsafe target: $target (would affect protected path: $p)"
        fi
    done
    if qsua_path_within "$target" "$src" || qsua_path_within "$src" "$target"; then
        die "Unsafe target: $target (overlaps source tree: $src)"
    fi
    if qsua_path_within "$target" "$state" || qsua_path_within "$state" "$target"; then
        die "Unsafe target: $target (overlaps backup directory: $state)"
    fi
}

# Re-check the canonical target after parent directories were created.
qsua_recheck_target() {
    local expected=$1 now
    [ ! -L "$expected" ] || die "Target must not be a symlink: $expected"
    if [ -e "$expected" ] && [ ! -d "$expected" ]; then
        die "Target exists and is not a directory: $expected"
    fi
    now=$(realpath -m -- "$expected") || die "Could not re-resolve target: $expected"
    [ "$now" = "$expected" ] || die "Target path changed during setup: $expected -> $now"
}

qsua_validate_rel_path() {
    local rel=$1 label=${2:-Relative path} rest part
    case "$rel" in ''|/*|*$'\n'*|*$'\r'*) die "Unsafe $label: $rel" ;; esac
    case "$rel" in */) die "Unsafe $label: $rel" ;; esac
    rest=$rel
    while :; do
        case "$rest" in
            */*) part=${rest%%/*}; rest=${rest#*/} ;;
            *) part=$rest; rest="" ;;
        esac
        case "$part" in ''|.|..) die "Unsafe $label: $rel" ;; esac
        [ -n "$rest" ] || break
    done
}

# Print the first symlinked parent directory of root/rel, if any.
qsua_first_symlink_parent() {
    local cur=$1 rest=$2 part
    while :; do
        case "$rest" in
            */*) part=${rest%%/*}; rest=${rest#*/} ;;
            *) break ;;
        esac
        cur="$cur/$part"
        if [ -L "$cur" ]; then printf '%s\n' "$cur"; return 0; fi
    done
    return 1
}
