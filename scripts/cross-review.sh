#!/usr/bin/env bash
# Launch one Codex CLI round of a PR cycle, detached in tmux session codex-<N>.
# Usage: cross-review.sh <fixer|verifier> <PR>
# Appends .claude/cross-review-guards.md (project env, forbidden commands,
# owner decisions not to re-raise) to the prompt when present.
set -euo pipefail

if [ "$#" -ne 2 ] || { [ "$1" != fixer ] && [ "$1" != verifier ]; }; then
  echo "usage: cross-review.sh <fixer|verifier> <PR>" >&2
  exit 2
fi
PRNUM="${2#\#}"

prompt="$(bash "$(dirname "$0")/cycle-prompt.sh" "$1" oneshot PR "$PRNUM")"
if [ -f .claude/cross-review-guards.md ]; then
  prompt="$prompt"$'\n\n'"$(cat .claude/cross-review-guards.md)"
fi

if [ -n "${CROSS_REVIEW_DRY_RUN:-}" ]; then printf '%s\n' "$prompt"; exit 0; fi

# Without criteria the verifier posts nothing and the watcher waits for a
# comment that never comes, so refuse here, before touching any live session.
if [ "$1" = verifier ]; then
  body="$(gh pr view "$PRNUM" --json body -q .body)"
  if ! grep -qiE '^#{1,6}[[:space:]]+acceptance criteria:?[[:space:]]*$' <<<"$body"; then
    echo "error: PR #$PRNUM has no \"## Acceptance criteria\" heading, so there is nothing to verify; peer not launched. Add the section to the PR body (gh pr edit $PRNUM), then rerun." >&2
    exit 1
  fi
fi

session="codex-$PRNUM"
tmux kill-session -t "$session" 2>/dev/null || true
# Prompt as an argv word, not send-keys: a multi-line paste needs Enter twice.
tmux new-session -d -s "$session" -c "$PWD" codex --yolo "$prompt"
echo "launched $1 one-shot for PR #$PRNUM in tmux session $session"
