#!/usr/bin/env bash
# Runs inside the terminal: shows the installation log while root installs fprintd.
log="$1"
done_file="$2"

tail -n +1 -f "$log" 2>/dev/null &
tail_pid=$!

while [ ! -e "$done_file" ]; do
    sleep 0.15
done

sleep 0.3
kill "$tail_pid" 2>/dev/null
wait "$tail_pid" 2>/dev/null
exit 0
