#!/usr/bin/env bash
# Local viewer for review runs: serves this folder on 127.0.0.1 only and opens the viewer.
# The page lists runs/ newest first and renders each transcript like a chat (prompt, reviewer messages,
# collapsible tool calls with their output). A run still in progress refreshes every 5s (scroll kept); finished runs never reload.
set -euo pipefail
PORT="${REVIEW_VIEW_PORT:-8765}"
cd "$(dirname "$0")"
URL="http://127.0.0.1:${PORT}/viewer/"
( sleep 1; open "$URL" 2>/dev/null || true ) &
echo "Review runs viewer: $URL  (Ctrl-C to stop)"
exec python3 -m http.server "$PORT" --bind 127.0.0.1
