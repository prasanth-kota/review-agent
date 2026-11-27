# review-agent

A Claude Code review agent in Docker that cannot see your local Claude sessions, memory or settings, but
reaches git the same way your machine does.

## Build

```bash
docker build -t review-agent:local .
trivy image --severity HIGH,CRITICAL review-agent:local
grype review-agent:local --only-fixed
```

## Run

```bash
./review.sh ~/code/my-service "Review the diff of origin/my-feature against origin/main"
REVIEW_POST=1 ./review.sh ~/code/my-service "Review PR #5 and post it with gh pr review --comment"
```

Prerequisites: a Claude Code OAuth token in `~/.claude-runner-token` (create one with `claude setup-token`; override the
path with `REVIEW_TOKEN_FILE` / `CLAUDE_TOKEN_FILE`), your SSH key loaded in the agent (`ssh-add -l`), Docker Desktop.

## What the container gets

| Thing | How | Never |
|---|---|---|
| Claude auth | `CLAUDE_CODE_OAUTH_TOKEN` read from the token file at run time, 0600 env file deleted on exit | baked into the image |
| Claude config | `reviewer/CLAUDE.md` + `reviewer/settings.json` in its own `$HOME/.claude` | host `~/.claude`, `~/.claude.json`, sessions, memory |
| Repo | the one repo, mounted read-only | `~/Developer`, `$HOME` |
| Git remotes | forwarded SSH agent + read-only `~/.gitconfig`, `known_hosts`; per-repo `.git/config` comes with the repo | private keys |
| GitHub API | `GH_TOKEN` only with `REVIEW_POST=1` | otherwise none |

Use a dedicated token (`claude setup-token`) so the agent's usage and audit trail stay separate from your own sessions.

Repos whose remote URL embeds a token (e.g. `https://user:token@github.com/...`) would expose that token to the
agent through the mounted `.git/config`; switch them to SSH remotes first.

## Logs and monitoring

Each run writes `runs/<timestamp>-<repo>/` (git-ignored):

| File | What |
|---|---|
| `prompt.txt` | what was asked |
| `review.md` | the review text |
| `result.json` | session id, turns, duration, token usage, cost estimate |
| `transcripts/-repo/<session>.jsonl` | every message, tool call and tool output of the session |

Watch a run live in another terminal:

```bash
tail -f "$(ls -td runs/*/ | head -1)"transcripts/-repo/*.jsonl | jq -r 'select(.type=="assistant") | .message.content[]? | (.text // ("tool: " + .name + " " + (.input|tostring)[0:120]))'
```

The cost in `result.json` is Claude Code's estimate; with an OAuth token, usage counts against that subscription's
limits rather than a per-token bill. For dashboards, Claude Code can export OpenTelemetry metrics
(`CLAUDE_CODE_ENABLE_TELEMETRY=1` plus `OTEL_*` exporter env vars) to a collector - not wired up here.

## Viewer

```bash
./view.sh
```

Serves this folder on `127.0.0.1:8765` only and opens `viewer/`: runs newest first, each transcript shown like a
chat (prompt, reviewer messages, collapsible tool calls with output). A run still in progress refreshes every 5s,
keeping your scroll position and open tool calls; finished runs never reload.
