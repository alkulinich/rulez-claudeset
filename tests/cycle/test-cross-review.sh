#!/usr/bin/env bash
# Tests for scripts/cross-review.sh. gh and tmux are faked on PATH and log their
# calls, so nothing touches the network. Only the last test uses real tmux, in a
# private socket directory. PR bodies are HTML, as GitHub renders them.

CROSS_REVIEW="$REPO_ROOT/scripts/cross-review.sh"

# run_cross <role> <pr body html> [gh exit code]
# Sets CR_OUT / CR_ERR / CR_RC, CR_TMUX and CR_GH (the fakes' call logs).
run_cross() {
  local dir; dir="$(mktemp -d)"
  cat > "$dir/gh" <<'FAKE'
#!/usr/bin/env bash
echo "$*" >> "$FAKE_DIR/gh.log"
[ "$1" = repo ] && { echo "${FAKE_REPO:-me/my.repo}"; exit 0; }
[ "$FAKE_GH_RC" -eq 0 ] || { echo "gh: no such PR" >&2; exit "$FAKE_GH_RC"; }
printf '%s\n' "$FAKE_BODY"
FAKE
  cat > "$dir/tmux" <<'FAKE'
#!/usr/bin/env bash
call="$*"; echo "${call%%$'\n'*}" >> "$FAKE_DIR/tmux.log"  # one line per call: drop the prompt's tail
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
  assert_contains "$CR_TMUX" "new-session -d -s codex-me/my+repo-40" "$1: session started"
  assert_eq "" "$(grep -v '^-L peers ' <<<"$CR_TMUX")" "$1: every tmux call uses the peers server"
  assert_contains "$CR_OUT" "tmux -L peers attach -t codex-me/my+repo-40" "$1: attach command printed"
}

test_cross_verifier_without_heading_is_refused() {
  run_cross verifier '<h2 dir="auto">Summary</h2><h2 dir="auto">Test plan</h2>'
  assert_cross_refused "verifier/no heading"
}

test_cross_verifier_prose_mention_is_refused() {
  run_cross verifier $'<p>Acceptance criteria</p>\n<h2>Acceptance criteria met?</h2>'
  assert_cross_refused "verifier/prose mention"
}

test_cross_verifier_fenced_example_is_refused() {
  run_cross verifier $'<pre><code>## Acceptance criteria\n</code></pre>'
  assert_cross_refused "verifier/fenced example"
}

test_cross_verifier_empty_body_is_refused() {
  run_cross verifier ""
  assert_cross_refused "verifier/empty body"
}

test_cross_verifier_with_heading_launches() {
  run_cross verifier $'<h2 dir="auto">Summary</h2>\n<h2 dir="auto">Acceptance criteria</h2>'
  assert_cross_launched "verifier/heading"
}

test_cross_verifier_heading_variants_launch() {
  run_cross verifier '<h3><strong>ACCEPTANCE Criteria:</strong></h3>'
  assert_cross_launched "verifier/mixed case, h3, bold, colon"
}

test_cross_verifier_inline_markup_and_spacing_launch() {
  run_cross verifier $'<h2 dir="auto">Acceptance   <strong>criteria</strong></h2>\n<hr>'
  assert_cross_launched "verifier/bold word, extra spaces"
  run_cross verifier $'<h2><a href="#x">Acceptance</a>\n<em>criteria</em> :</h2>'
  assert_cross_launched "verifier/link, line break, spaced colon"
  run_cross verifier $'<h2>Acceptance\xc2\xa0criteria</h2>'
  assert_cross_launched "verifier/nonbreaking space"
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
  assert_not_contains "$CR_GH" "pulls/40" "fixer: PR body never read"
}

# Real tmux. TMUX is unset and TMUX_TMPDIR is private, so "default" here is a
# stand-in: even if the script regresses, the user's own server is out of reach.
test_cross_peer_kill_server_spares_default_server() {
  command -v tmux >/dev/null || { echo "  skip: no tmux"; return 0; }
  local dir; dir="$(mktemp -d)"
  printf '#!/usr/bin/env bash\nif [ -e "%s/kill" ]; then tmux kill-server; else sleep 60; fi\n' "$dir" > "$dir/codex"
  printf '#!/usr/bin/env bash\necho "$FAKE_REPO"\n' > "$dir/gh"
  chmod +x "$dir/codex" "$dir/gh"
  (
    unset TMUX TMUX_PANE CROSS_REVIEW_DRY_RUN
    export TMUX_TMPDIR="$dir" PATH="$dir:$PATH" FAKE_REPO
    for FAKE_REPO in me/web-api me-web/api; do bash "$CROSS_REVIEW" fixer 40 >/dev/null; done
    FAKE_REPO=me/web.api
    tmux new-session -d -s mine sleep 60
    bash "$CROSS_REVIEW" fixer 40 >/dev/null
    tmux -L peers list-panes -a -F '#{session_name} #{pane_pid}' > "$dir/first"
    bash "$CROSS_REVIEW" fixer 40 >/dev/null
    tmux -L peers list-panes -a -F '#{session_name} #{pane_pid}' > "$dir/second"
    touch "$dir/kill"
    bash "$CROSS_REVIEW" fixer 40 >/dev/null
    for _ in $(seq 50); do tmux -L peers ls >/dev/null 2>&1 || break; sleep 0.1; done
    tmux -L peers ls >/dev/null 2>&1 && echo alive > "$dir/peers"
    tmux ls -F '#{session_name}' > "$dir/default" 2>/dev/null
    tmux kill-server 2>/dev/null
    tmux -L peers kill-server 2>/dev/null
  )
  assert_eq "codex-me-web/api-40 codex-me/web+api-40 codex-me/web-api-40" "$(cut -d' ' -f1 "$dir/second" | LC_ALL=C sort | xargs)" "relaunch: one session per repo"
  assert_eq "$(grep -v '+' "$dir/first")" "$(grep -v '+' "$dir/second")" "relaunch: same PR number in similarly named repos untouched"
  assert_eq "1" "$(cmp -s "$dir/first" "$dir/second"; echo $?)" "relaunch: old session replaced"
  assert_eq "" "$(cat "$dir/peers" 2>/dev/null)" "peer kill-server: peers server gone"
  assert_eq "mine" "$(cat "$dir/default")" "peer kill-server: default server alive"
  rm -rf "$dir"
}
