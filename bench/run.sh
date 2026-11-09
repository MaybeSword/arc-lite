#!/bin/sh
# Opens the first N URLs of bench/urls-30.txt in a throwaway profile and prints the
# total memory of ArcLite plus its WebKit helpers at each sample time.
#
#   bench/run.sh APP N "120 900"
#
# EXTRA_CONFIG adds config lines (e.g. "content-blocking = true"). FILTERS points at a
# filters folder from an earlier run, so blocking lists are compiled before the first page loads.
#
# The profile turns off session restore and memory-pressure discards, so the numbers
# don't depend on whatever else the Mac is doing. Everything else is the default config.
set -e
APP=$1; N=$2; SAMPLES=${3:-"120 900"}
ROOT=$(cd "$(dirname "$0")/.." && pwd)
DIR=$(mktemp -d /tmp/arclite-bench.XXXXXX)
head -n "$N" "$ROOT/bench/urls-30.txt" > "$DIR/urls"
printf 'restore-session = false\ntab-discard-on-memory-pressure = false\n%b\n' "${EXTRA_CONFIG:-}" > "$DIR/config"
[ -n "$FILTERS" ] && cp -R "$FILTERS" "$DIR/filters"
# A run on a Mac that's already short of memory isn't comparable; say how much was free.
FREE=$(memory_pressure 2>/dev/null | awk '/free percentage/ {print $NF}')
open -n "$APP" --args --config "$DIR/config" --open-urls-file "$DIR/urls"
sleep 3
PID=$(pgrep -n -x ArcLite)
START=$(date +%s)
for t in $SAMPLES; do
  while [ $(( $(date +%s) - START )) -lt "$t" ]; do sleep 5; done
  line=$("$ROOT/scripts/measure-memory.sh" "$PID" | tail -1)
  echo "tabs=$N t=${t}s free_at_start=$FREE $line"
done
kill "$PID"; sleep 2
rm -rf "$DIR"
