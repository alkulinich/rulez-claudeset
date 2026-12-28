#!/usr/bin/env bash
# Launch one Codex CLI round of a PR cycle, detached in tmux session
# codex-<owner>/<repo>-<N> on the separate tmux server `peers`; prints the attach
# command.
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
# Match GitHub's rendered HTML, not the markdown: fenced examples are not
# headings, and indented, closed (`## x ##`) and underlined ones are. Inline
# tags and runs of whitespace don't show, so drop them before matching.
if [ "$1" = verifier ]; then
  body="$(gh api "repos/{owner}/{repo}/pulls/$PRNUM" -H 'Accept: application/vnd.github.html+json' -q .body_html)"
  body="${body//$'\xc2\xa0'/ }"  # nonbreaking space, e.g. pasted from rich text
  body="$(tr -s '[:space:]' ' ' <<<"$body" | sed -E 's#</?([a-gi-z]|h[^1-6])[^>]*>##g' | tr -s ' ')"
  if ! grep -qiE '<h[1-6][^>]*> ?acceptance criteria ?:? ?</h[1-6]>' <<<"$body"; then
    echo "error: PR #$PRNUM has no \"## Acceptance criteria\" heading, so there is nothing to verify; peer not launched. Add the section to the PR body (gh pr edit $PRNUM), then rerun." >&2
    exit 1
  fi
fi

# PR numbers repeat across repos. tmux rewrites `.` in session names; `+` cannot
# occur in a GitHub name, so web.api and web-api stay distinct.
repo="$(gh repo view --json nameWithOwner -q .nameWithOwner)"
session="codex-${repo//./+}-$PRNUM"
# Own server: the peer inherits $TMUX, so a stray `tmux kill-server` in it must
# not reach the user's sessions. Guards against accidents, not a sandbox.
# `=` is an exact match; a bare name for PR 4 would also match PR 44.
tmux -L peers kill-session -t "=$session" 2>/dev/null || true
# Prompt as an argv word, not send-keys: a multi-line paste needs Enter twice.
tmux -L peers new-session -d -s "$session" -c "$PWD" codex --yolo "$prompt"
echo "launched $1 one-shot for PR #$PRNUM in tmux session $session; attach: tmux -L peers attach -t $session"
