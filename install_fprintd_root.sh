#!/usr/bin/env bash
# Runs as root through pkexec. Logs the package installation and leaves
# markers so the plugin can open a terminal when authentication succeeds.
set -u

log="$1"
started="$2"
done_file="$3"
shift 3

mkdir -p "$(dirname "$log")" 2>/dev/null || true
: > "$log"
printf '%s\n' "$$" > "$started"

{
    printf 'Running: %s\n\n' "$*"
    "$@"
    rc=$?
    printf '\n'
    if [ "$rc" -eq 0 ]; then
        printf 'fprintd installation finished successfully.\n'
    else
        printf 'fprintd installation failed (exit code %s).\n' "$rc"
    fi
    printf '%s\n' "$rc" > "$done_file"
} >> "$log" 2>&1

exit "$rc"
