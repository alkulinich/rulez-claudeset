#!/usr/bin/env bash
# Tests for scripts/cross-review.sh. gh and tmux are faked on PATH, so nothing
# touches the network or starts a session; each fake logs its calls.

CROSS_REVIEW="$REPO_ROOT/scripts/cross-review.sh"

# run_cross <role> <pr body> [gh exit code]
# Sets CR_OUT / CR_ERR / CR_RC, CR_TMUX and CR_GH (the fakes' call logs).
run_cross() {
  local dir; dir="$(mktemp -d)"
  cat > "$dir/gh" <<'FAKE'
#!/usr/bin/env bash
echo "$*" >> "$FAKE_DIR/gh.log"
[ "$FAKE_GH_RC" -eq 0 ] || { echo "gh: no such PR" >&2; exit "$FAKE_GH_RC"; }
printf '%s\n' "$FAKE_BODY"
FAKE
  cat > "$dir/tmux" <<'FAKE'
#!/usr/bin/env bash
echo "$*" >> "$FAKE_DIR/tmux.log"
FAKE
  chmod +x "$dir/gh" "$dir/tmux"
  touch "$dir/gh.log" "$dir/tmux.log"
  CR_OUT="$(cd "$dir" && env -u CROSS_REVIEW_DRY_RUN PATH="$dir:$PATH" FAKE_DIR="$dir" \
    FAKE_BODY="$2" FAKE_GH_RC="${3:-0}" bash "$CROSS_REVIEW" "$1" 40 2>"$dir/err")"
  CR_RC=$?
  CR_ERR="$(cat "$dir/err")"
  CR_TMUX="$(cat "$dir/tmux.log")"
  CR_GH="$(cat "$dir/gh.log")"
  rm -rf "$dir"
}

assert_cross_refused() {
  assert_eq "1" "$CR_RC" "$1: exit 1"
  assert_contains "$CR_ERR" "PR #40 has no \"## Acceptance criteria\" heading" "$1: reason printed"
  assert_eq "" "$CR_TMUX" "$1: tmux never called"
}

assert_cross_launched() {
  assert_eq "0" "$CR_RC" "$1: exit 0"
  assert_contains "$CR_TMUX" "new-session -d -s codex-40" "$1: session started"
  assert_contains "$CR_OUT" "launched" "$1: launch reported"
}

test_cross_verifier_without_heading_is_refused() {
  run_cross verifier $'## Summary\n- x\n\n## Test plan\n- [ ] y'
  assert_cross_refused "verifier/no heading"
}

test_cross_verifier_prose_mention_is_refused() {
  run_cross verifier $'## Summary\nAcceptance criteria are in the issue.\n## Acceptance criteria met?'
  assert_cross_refused "verifier/prose mention"
}

test_cross_verifier_empty_body_is_refused() {
  run_cross verifier ""
  assert_cross_refused "verifier/empty body"
}

test_cross_verifier_with_heading_launches() {
  run_cross verifier $'## Summary\n- x\n\n## Acceptance criteria\n- [ ] y'
  assert_cross_launched "verifier/heading"
}

test_cross_verifier_heading_variants_launch() {
  run_cross verifier $'## Summary\r\n- x\r\n\r\n### ACCEPTANCE Criteria\r\n- [ ] y\r'
  assert_cross_launched "verifier/mixed case, h3, CRLF"
}

test_cross_verifier_gh_failure_does_not_launch() {
  run_cross verifier "" 4
  assert_eq "4" "$CR_RC" "verifier/gh failure: gh's exit code"
  assert_contains "$CR_ERR" "gh: no such PR" "verifier/gh failure: gh's error shown"
  assert_eq "" "$CR_TMUX" "verifier/gh failure: tmux never called"
}

test_cross_fixer_skips_the_check() {
  run_cross fixer "no heading"
  assert_cross_launched "fixer/no heading"
  assert_eq "" "$CR_GH" "fixer: gh never called"
}
