#!/usr/bin/env bash
# Run an isolated Claude Code review of one repo.
#
#   ./review.sh <repo-path> "<prompt>"        e.g. ./review.sh ~/code/my-service "Review PR #5 against main"
#   REVIEW_POST=1 ./review.sh ...             also pass a GitHub token so the agent may post the review (gh)
#
# Isolation: only <repo-path> is mounted (read-only), the container has its own empty HOME (no host ~/.claude,
# sessions, memory or settings), runs as a non-root user with all capabilities dropped.
# Auth: CLAUDE_CODE_OAUTH_TOKEN is read at run time from ~/.claude-runner-token (or REVIEW_TOKEN_FILE) into a
# 0600 env file that is deleted on exit; it is never baked into the image or printed.
# Git: the host SSH agent is forwarded (keys never enter the container), and ~/.gitconfig + known_hosts are
# mounted read-only, so remotes, insteadOf rewrites and per-repo .git/config behave as on the host.
set -euo pipefail

REPO="${1:?usage: review.sh <repo-path> \"<prompt>\"}"
PROMPT="${2:?usage: review.sh <repo-path> \"<prompt>\"}"
IMAGE="${REVIEW_IMAGE:-review-agent:local}"
TOKEN_FILE="${REVIEW_TOKEN_FILE:-$HOME/.claude-runner-token}"

REPO="$(cd "$REPO" && pwd)"
git -C "$REPO" rev-parse --git-dir >/dev/null

ENV_FILE="$(mktemp -t review-agent-env)"
chmod 600 "$ENV_FILE"
trap 'rm -f "$ENV_FILE"' EXIT

[[ -s "$TOKEN_FILE" ]] || { echo "review.sh: no Claude token at $TOKEN_FILE (set REVIEW_TOKEN_FILE)" >&2; exit 1; }
printf 'CLAUDE_CODE_OAUTH_TOKEN=%s\n' "$(grep -v -E '^[[:space:]]*(#|$)' "$TOKEN_FILE" | tail -1 | tr -d '[:space:]')" > "$ENV_FILE"
if [[ "${REVIEW_POST:-0}" == 1 ]]; then
  printf 'GH_TOKEN=%s\n' "$(gh auth token)" >> "$ENV_FILE"
fi

# Docker Desktop for Mac exposes the host SSH agent at this fixed path, owned root:root 0660, so the non-root
# reviewer user joins group 0 only to reach that socket.
SSH_SOCK="/run/host-services/ssh-auth.sock"
SOCK_GROUP=(--group-add 0)
[[ "$(uname)" == Darwin ]] || { SSH_SOCK="${SSH_AUTH_SOCK:?start an ssh-agent}"; SOCK_GROUP=(); }

# Every run keeps its own record under runs/<timestamp>-<repo>/:
#   prompt.txt      what was asked
#   result.json     Claude's final JSON (result text, session id, turns, duration, token usage, cost)
#   review.md       the review text
#   transcripts/    the full session transcript (JSONL: every tool call and output), from the container's
#                   ~/.claude/projects - a dedicated folder, never your own ~/.claude
# Repo name for the run title: owner/name from origin, following local-path clones back to their own origin.
ORIGIN_URL="$(git -C "$REPO" remote get-url origin 2>/dev/null || true)"
for _ in 1 2 3; do
  [[ "$ORIGIN_URL" == /* && -d "$ORIGIN_URL" ]] || break
  ORIGIN_URL="$(git -C "$ORIGIN_URL" remote get-url origin 2>/dev/null || true)"
done
ORIGIN_URL="${ORIGIN_URL%.git}"
REPO_NAME="$(basename "$(dirname "$ORIGIN_URL")" 2>/dev/null)/$(basename "$ORIGIN_URL")"
REPO_NAME="${REPO_NAME##*:}"
[[ -n "$ORIGIN_URL" ]] || REPO_NAME="$(basename "$REPO")"
# Branch under review: the checked-out branch, else (detached review copies) the remote branch containing HEAD.
REPO_REF="$(git -C "$REPO" symbolic-ref --short -q HEAD || true)"
if [[ -z "$REPO_REF" ]]; then
  REPO_REF="$(git -C "$REPO" branch -r --contains HEAD 2>/dev/null | sed -E 's#^ *(origin/)?##' | grep -v -E '^(HEAD|master|main|develop)( |$)|->' | head -1)"
fi
[[ -n "$REPO_REF" ]] || REPO_REF="$(git -C "$REPO" rev-parse --short HEAD)"
REVIEW_BRANCH="${REVIEW_BRANCH:-$REPO_REF}"
# Open PR for that branch, if any (REVIEW_PR overrides).
PR_NUMBER="${REVIEW_PR:-$(gh pr list -R "$REPO_NAME" --head "$REVIEW_BRANCH" --state all --json number --jq '.[0].number // empty' 2>/dev/null || true)}"
DIRTY="$(git -C "$REPO" status --porcelain | wc -l | tr -d ' ')"
RUN_DIR="$(cd "$(dirname "$0")" && pwd)/runs/$(date +%Y%m%d-%H%M%S)-${REPO_NAME//\//__}-$$"
mkdir -p "$RUN_DIR/transcripts"
printf '%s\n' "$PROMPT" > "$RUN_DIR/prompt.txt"
jq -n --arg repo "$REPO_NAME" --arg ref "$REVIEW_BRANCH" --arg head "$(git -C "$REPO" rev-parse --short HEAD)" \
  --arg pr "$PR_NUMBER" --argjson uncommitted "$DIRTY" --arg started "$(date -u +%FT%TZ)" \
  '{repo:$repo, ref:$ref, head:$head, pr:(if $pr == "" then null else ($pr|tonumber) end), uncommitted_files:$uncommitted, started:$started}' > "$RUN_DIR/meta.json"

# REVIEW_PROFILE=tests swaps in the blind test-review instructions (reviewer-tests/CLAUDE.md) for this run.
PROFILE_MOUNT=()
if [ "${REVIEW_PROFILE:-}" = "tests" ]; then
  PROFILE_MOUNT=(-v "$(cd "$(dirname "$0")" && pwd)/reviewer-tests/CLAUDE.md:/home/reviewer/.claude/CLAUDE.md:ro")
  jq '. + {kind: "tests"}' "$RUN_DIR/meta.json" > "$RUN_DIR/meta.tmp" && mv "$RUN_DIR/meta.tmp" "$RUN_DIR/meta.json"
fi

docker run --rm -i \
  -v "$RUN_DIR/transcripts:/home/reviewer/.claude/projects" \
  --env-file "$ENV_FILE" \
  --cap-drop ALL --security-opt no-new-privileges "${SOCK_GROUP[@]}" \
  -v "$SSH_SOCK:/ssh-agent" -e SSH_AUTH_SOCK=/ssh-agent \
  -v "$HOME/.gitconfig:/home/reviewer/.gitconfig:ro" \
  -v "$HOME/.ssh/known_hosts:/home/reviewer/.ssh/known_hosts:ro" \
  -v "$REPO:/repo:ro" \
  ${PROFILE_MOUNT[@]+"${PROFILE_MOUNT[@]}"} \
  -e GIT_CONFIG_COUNT=1 -e GIT_CONFIG_KEY_0=safe.directory -e GIT_CONFIG_VALUE_0=/repo \
  "$IMAGE" -p "$PROMPT" --output-format json > "$RUN_DIR/result.json"

jq -r '.result // empty' "$RUN_DIR/result.json" | tee "$RUN_DIR/review.md"
jq -r '"\nrun: \(input_filename | sub("/result.json$"; ""))  turns=\(.num_turns) duration=\((.duration_ms/1000)|floor)s cost=$\(.total_cost_usd // 0 | . * 100 | round / 100) session=\(.session_id)"' "$RUN_DIR/result.json" >&2
