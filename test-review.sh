#!/usr/bin/env bash
# Blind review of the tests a change adds or modifies: flags duplicate, trivial and implementation-detail tests.
#
#   ./test-review.sh <repo-path> [base-ref]     base-ref defaults to origin/develop, then origin/main
#
# The reviewer sees only the code and this neutral instruction, never the author's intent or PR text.
set -euo pipefail
REPO="${1:?usage: test-review.sh <repo-path> [base-ref]}"
BASE="${2:-}"
if [ -z "$BASE" ]; then
  for b in origin/develop origin/main origin/master; do
    if git -C "$REPO" rev-parse -q --verify "$b" >/dev/null; then BASE=$b; break; fi
  done
fi
PROMPT="Review only the tests added or modified in this change: committed changes \`git diff ${BASE}...HEAD\` plus uncommitted ones (\`git diff HEAD\` and untracked test files). Classify every added or modified test case as your instructions say, after checking the existing test suite for overlap. Do not review the non-test code except to judge what the tests cover. Do not modify files."
REVIEW_PROFILE=tests exec "$(cd "$(dirname "$0")" && pwd)/review.sh" "$REPO" "$PROMPT"
