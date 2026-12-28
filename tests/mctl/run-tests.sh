#!/usr/bin/env bash
# Test runner for mctl. Sources helpers.sh and invokes each test_* function
# defined in tests/mctl/test-*.sh. No external test framework needed.
set -uo pipefail

TESTS_RUN=0
TESTS_FAILED=0

DIR="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=helpers.sh
source "$DIR/helpers.sh"

# All sandboxes live here. Kept when a check fails, for debugging.
SANDBOX_ROOT="$(mktemp -d -t mctl-test.XXXXXX)" || exit 1
cleanup() {
  if [ "$TESTS_FAILED" -eq 0 ]; then
    rm -rf "$SANDBOX_ROOT"
  else
    printf 'sandboxes kept: %s\n' "$SANDBOX_ROOT"
  fi
}
trap cleanup EXIT

for f in "$DIR"/test-*.sh; do
  [ -f "$f" ] || continue
  # shellcheck disable=SC1090
  source "$f"
done

for fn in $(declare -F | awk '{print $3}' | grep '^test_' || true); do
  printf '%s\n' "$fn"
  "$fn"
done

printf '\n%d tests run, %d failed\n' "$TESTS_RUN" "$TESTS_FAILED"
[ "$TESTS_FAILED" -eq 0 ]
