#!/usr/bin/env bash
# Run every sandboxed QuickShellUA installer test and print a PASS/FAIL summary.
set -uo pipefail
export LC_ALL=C

TESTS_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
passed=0
failed=0
failed_names=()

for test_file in "$TESTS_DIR"/test_*.sh; do
    [ -f "$test_file" ] || continue
    name=$(basename -- "$test_file")
    if bash "$test_file"; then
        printf 'PASS %s\n' "$name"
        passed=$((passed + 1))
    else
        printf 'FAIL %s\n' "$name" >&2
        failed=$((failed + 1))
        failed_names+=("$name")
    fi
done

printf '\nInstaller test summary: %d passed, %d failed\n' "$passed" "$failed"
if [ "$failed" -ne 0 ]; then
    printf 'Failed: %s\n' "${failed_names[*]}" >&2
    exit 1
fi
[ "$passed" -gt 0 ] || { printf 'No installer tests found in %s\n' "$TESTS_DIR" >&2; exit 1; }
exit 0
