#!/bin/sh
# Opens the first N URLs of bench/urls-30.txt in a throwaway profile and prints the
# total memory of ArcLite plus its WebKit helpers at each sample time.
#
#   bench/run.sh APP N "120 900"
#
# The profile turns off session restore and memory-pressure discards, so the numbers
# don't depend on whatever else the Mac is doing. Everything else is the default config.
set -e
APP=$1; N=$2; SAMPLES=${3:-"120 900"}
ROOT=$(cd "$(dirname "$0")/.." && pwd)
DIR=$(mktemp -d /tmp/arclite-bench.XXXXXX)
head -n "$N" "$ROOT/bench/urls-30.txt" > "$DIR/urls"
printf 'restore-session = false\ntab-discard-on-memory-pressure = false\nfirst-run = false\n' > "$DIR/config"
open -n "$APP" --args --config "$DIR/config" --open-urls-file "$DIR/urls"
sleep 3
PID=$(pgrep -n -x ArcLite)
START=$(date +%s)
for t in $SAMPLES; do
  while [ $(( $(date +%s) - START )) -lt "$t" ]; do sleep 5; done
  line=$("$ROOT/scripts/measure-memory.sh" "$PID" | tail -1)
  echo "tabs=$N t=${t}s $line"
done
kill "$PID"; sleep 2
rm -rf "$DIR"
