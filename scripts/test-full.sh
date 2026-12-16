#!/bin/sh
# Read-only integration inputs. Supply a copy of the sidebar to test another profile.
set -eu
cd "$(dirname "$0")/.."
: "${ARC_SIDEBAR_FILE:=$HOME/Library/Application Support/Arc/StorableSidebar.json}"
: "${FILTER_LIST_DIR:?Point FILTER_LIST_DIR at a directory containing easylist.txt and easyprivacy.txt}"
for input in "$ARC_SIDEBAR_FILE" "$FILTER_LIST_DIR/easylist.txt" "$FILTER_LIST_DIR/easyprivacy.txt"; do
    [ -s "$input" ] || { echo "Missing or empty input: $input" >&2; exit 1; }
done
export ARC_SIDEBAR_FILE FILTER_LIST_DIR REAL_WALLPAPERS=1
if [ "${ARCLITE_HEADLESS:-0}" = 1 ]; then
    : "${ARCLITE_FFMPEG:=$(command -v ffmpeg || true)}"
    [ -x "$ARCLITE_FFMPEG" ] || { echo "Set ARCLITE_FFMPEG to an installed ffmpeg executable" >&2; exit 1; }
    export ARCLITE_FFMPEG
fi
exec swift test "$@"
