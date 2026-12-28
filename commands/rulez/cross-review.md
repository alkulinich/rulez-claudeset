# Cross-review — Claude watcher + Codex CLI one-shot peer

Run a PR review/fix cycle across two models when the peer is **Codex CLI**, which
cannot run a durable watcher. Claude runs its role as a normal `/rulez:cycle`
watcher; Codex runs the complementary role as one round per launch, detached in
tmux session `codex-<owner>/<repo>-<N>` on a separate tmux server, `peers`, so a peer that runs
`tmux kill-server` cannot take your own sessions with it. Comment channels are
unchanged, so the PR record looks like a normal two-watcher cycle.

## Usage

`/rulez:cross-review <fixer|verifier> <loop|goal> PR <#n | n>`

The first word is **Claude's** role; Codex takes the opposite one
(Claude `fixer` → Codex `verifier`, Claude `verifier` → Codex `fixer`).

Project guards (env to source, forbidden commands, owner decisions not to
re-raise) go in `.claude/cross-review-guards.md`; they are appended to every
peer prompt. Requires `tmux` and `codex` on PATH.

The PR body must have a `## Acceptance criteria` heading with a checklist under
it, however the PR was created. The verifier checks the PR against that list;
`cross-review.sh verifier` refuses to launch when the heading is missing.

Codex **desktop** can run durable watchers — use `/rulez:cycle` on both sides there.

## Instructions

0. **Track command:** `~/.claude/skills/rulez-claudeset/scripts/set-current-command.sh cross-review`

1. **Parse** `<role> <mode> PR <n>`. Show Usage and stop if `role` is not
   fixer|verifier, `mode` is not loop|goal, or the third word is not `PR`.
   Set `peer-role` to the opposite of `role`.

2. **Build Claude's prompt:**
   `bash ~/.claude/skills/rulez-claudeset/scripts/cycle-prompt.sh <role> <mode> PR <n>`
   If it exits nonzero, show stderr and stop. Append this paragraph to the output:

   > Cross-review peer: after you post a round comment of your own
   > (`## Verification round` or `## Fixed — …`) that does
   > not say `Result: No findings.`, relaunch the Codex peer with
   > `~/.claude/skills/rulez-claudeset/scripts/cross-review.sh <peer-role> <n>`
   > (it replaces this PR's previous session). Never relaunch after an idle tick.
   > If the relaunch exits nonzero, stop watching and notify me with its error:
   > no peer is running, so no reply will come.

3. **Launch the peer now if it acts first** — i.e. `peer-role` is `verifier`:
   run `~/.claude/skills/rulez-claudeset/scripts/cross-review.sh verifier <n>`.
   If it fails, show the error and stop. A `fixer` peer waits for Claude's first round.

4. **Auto-start the watcher.** Invoke the `<mode>` skill via the Skill tool with
   the prompt from step 2. That turns this agent into the watcher; do not also
   run the protocol yourself.

5. Tell the user: Claude's role/mode, the peer role, whether the peer was
   launched, and `tmux -L peers attach -t codex-<owner>/<repo>-<n>` to watch it (the launcher
   prints the exact command; a dot in the repo name becomes `+`). Stop.
