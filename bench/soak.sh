#!/bin/sh
# Stability run: 8 Spaces, the 30 bench pages, and a short discard timeout so tabs keep
# unloading and reloading. Every cycle reselects every page (SIGUSR1), waits, then closes
# all unpinned tabs (SIGUSR2). Prints the app's own footprint each cycle so growth shows up,
# fails if the app dies, and runs `leaks` at the end.
#
#   bench/soak.sh APP MINUTES
set -e
APP=$1; MINUTES=${2:-60}
ROOT=$(cd "$(dirname "$0")/.." && pwd)
DIR=$(mktemp -d /tmp/arclite-soak.XXXXXX)
cp "$ROOT/bench/urls-30.txt" "$DIR/urls"
{
  printf 'restore-session = false\ntab-discard-timeout = 2m\ntab-freeze-timeout = 1m\ntab-lifecycle-interval = 10s\n'
  for s in One Two Three Four Five Six Seven Eight; do echo "space = $s,auto,dot"; done
} > "$DIR/config"
open -n "$APP" --args --config "$DIR/config" --open-urls-file "$DIR/urls"
sleep 5
PID=$(pgrep -n -x ArcLite)
END=$(( $(date +%s) + MINUTES * 60 ))
n=0
while [ "$(date +%s)" -lt "$END" ]; do
  n=$((n + 1))
  kill -USR1 "$PID" 2>/dev/null || { echo "cycle $n: ArcLite is gone"; exit 1; }
  sleep 150
  kill -0 "$PID" 2>/dev/null || { echo "cycle $n: ArcLite died while loading"; exit 1; }
  app=$(footprint -p "$PID" --noCategories 2>/dev/null | awk '/Footprint:/ {for (i = 1; i < NF; i++) if ($i == "Footprint:") {print $(i+1), $(i+2); exit}}')
  total=$("$ROOT/scripts/measure-memory.sh" "$PID" | tail -1 | awk '{print $NF}')
  echo "cycle $n: app $app, total ${total} MB"
  kill -USR2 "$PID"
  sleep 30
done
leaks "$PID" 2>/dev/null | grep -E "leaks for|total leaked" | head -2
kill "$PID"
rm -rf "$DIR"
echo "survived $n cycles"
