#!/usr/bin/env bash
# Run Claude Code in an isolated container whose HOME is the directory you start it with (mounted at
# /work). Sessions, transcripts, history, settings and memory live in <dir>/.claude and <dir>/.claude.json,
# so they survive container restarts and --continue / --resume work across runs. Nothing from this
# machine's own Claude setup (~/.claude, ~/.claude.json, preferences, plugins, MCP servers) is imported.
# The container itself is still removed when it stops.
#
# One-off (container exits with Claude):
#   ./claude-ephemeral.sh [dir] [claude args...]       dir defaults to the current directory, mounted at /work
#   ./claude-ephemeral.sh . -p "explain this repo"
#
# Long-running (keep one container up, attach to it as often as you like):
#   ./claude-ephemeral.sh start [dir]     start it in the background (name: claude-ephemeral, or CLAUDE_NAME)
#   ./claude-ephemeral.sh claude [args]   run Claude inside it (--continue picks up earlier sessions in <dir>)
#   ./claude-ephemeral.sh shell           open a bash shell inside it
#   ./claude-ephemeral.sh stop            stop and remove it; <dir> and its sessions stay
#
# Only <dir> is visible to Claude (read-write). Token: ~/.claude-runner-token (or CLAUDE_TOKEN_FILE),
# passed through a 0600 env file deleted right after the container starts. Anthropic-side retention still
# follows the account's settings.
set -euo pipefail

IMAGE="${CLAUDE_IMAGE:-review-agent:local}"
NAME="${CLAUDE_NAME:-claude-ephemeral}"
TOKEN_FILE="${CLAUDE_TOKEN_FILE:-$HOME/.claude-runner-token}"

TTY=(-i); [[ -t 0 && -t 1 ]] && TTY=(-it)

run_container() {   # run_container <dir> <docker run flags...> -- <command...>
  local dir="$1"; shift
  [[ -s "$TOKEN_FILE" ]] || { echo "no Claude token at $TOKEN_FILE (set CLAUDE_TOKEN_FILE)" >&2; exit 1; }
  ENV_FILE="$(mktemp -t claude-ephemeral-env)"
  chmod 600 "$ENV_FILE"
  trap 'rm -f "$ENV_FILE"' EXIT
  printf 'CLAUDE_CODE_OAUTH_TOKEN=%s\n' \
    "$(grep -v -E '^[[:space:]]*(#|$)' "$TOKEN_FILE" | tail -1 | tr -d '[:space:]')" > "$ENV_FILE"
  # HOME=/work: Claude keeps its state in the mounted directory, not in the image or on this machine's HOME.
  docker run --rm --env-file "$ENV_FILE" -e HOME=/work \
    --cap-drop ALL --security-opt no-new-privileges \
    -v "$dir:/work" -w /work "$@"
}

case "${1:-}" in
  start)
    dir="$(cd "${2:-.}" && pwd)"
    run_container "$dir" -d --name "$NAME" --entrypoint sleep "$IMAGE" infinity >/dev/null
    echo "started $NAME on $dir; use: $0 claude | $0 shell | $0 stop"
    ;;
  claude)
    shift; docker exec "${TTY[@]}" "$NAME" claude "$@" ;;
  shell)
    docker exec "${TTY[@]}" "$NAME" bash ;;
  stop)
    docker stop -t 2 "$NAME" >/dev/null && echo "stopped $NAME (container removed; sessions kept in its directory)" ;;
  *)
    dir="$(cd "${1:-.}" && pwd)"; [[ $# -gt 0 ]] && shift
    run_container "$dir" "${TTY[@]}" "$IMAGE" "$@"
    ;;
esac
