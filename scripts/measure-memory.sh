#!/bin/sh
# Sums the memory of one ArcLite process plus the WebKit XPC processes it owns
# (WebContent, Networking, GPU).
#
# Usage: scripts/measure-memory.sh [PID]
#   PID defaults to the newest running ArcLite (pgrep -n -x ArcLite).
#
# How the helpers are found: WebKit XPC services are children of launchd, not of ArcLite, so
# `ps` parent pids do not help. `launchctl print pid/<PID>` lists the XPC services that
# process created, with their pids. That is exact per app instance, no root needed.
#
# Columns: RSS from `ps` (resident pages, counts shared framework pages in every process, so the
# sum over-counts) and phys_footprint from `footprint` (dirty + compressed memory charged to the
# process, the number Activity Monitor shows as "Memory"; the better RAM measure).
# Limits: the GPU process may be shared with other WebKit clients of the same app only, but
# Networking and GPU are per-app and stay alive when all tabs are unloaded. footprint needs the
# processes to be yours (no sudo needed for your own processes).
set -e
PID=${1:-$(pgrep -n -x ArcLite || true)}
[ -n "$PID" ] || { echo "no ArcLite process" >&2; exit 1; }
HELPERS=$(launchctl print "pid/$PID" 2>/dev/null | sed -n '/services = {/,/}/p' \
  | awk '$1 ~ /^[0-9]+$/ && $1 != 0 && $3 ~ /com.apple.WebKit/ {print $1}')

foot_kb() {
  # Footprint in KB from footprint's summary line ("Footprint: 13 MB" or "Footprint: 812 KB").
  footprint -p "$1" --noCategories 2>/dev/null | awk '/Footprint:/ {
    for (i = 1; i <= NF; i++) if ($i == "Footprint:") { v = $(i+1); u = $(i+2) }
    if (u == "GB") v *= 1048576; else if (u == "MB") v *= 1024; else if (u == "B") v /= 1024
    printf "%d", v; exit }'
}

printf "%-8s %-12s %10s %12s\n" PID KIND RSS_MB FOOTPRINT_MB
TR=0; TF=0; NWC=0
for p in $PID $HELPERS; do
  rss=$(ps -o rss= -p "$p" 2>/dev/null | tr -d ' ')
  [ -n "$rss" ] || continue
  cmd=$(ps -o comm= -p "$p")
  case "$cmd" in
    *WebContent*) kind=WebContent; NWC=$((NWC + 1)) ;;
    *Networking*) kind=Networking ;;
    *GPU*) kind=GPU ;;
    *) kind=ArcLite ;;
  esac
  f=$(foot_kb "$p"); f=${f:-0}
  printf "%-8s %-12s %10.1f %12.1f\n" "$p" "$kind" "$(echo "$rss/1024" | bc -l)" "$(echo "$f/1024" | bc -l)"
  TR=$((TR + rss)); TF=$((TF + f))
done
printf "TOTAL    %-12s %10.1f %12.1f\n" "${NWC}xWC" "$(echo "$TR/1024" | bc -l)" "$(echo "$TF/1024" | bc -l)"
