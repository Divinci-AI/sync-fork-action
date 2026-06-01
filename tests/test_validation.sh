#!/usr/bin/env bash
# Unit tests: input validation and injection guards.
# These run sync.sh directly; each rejection happens before any git/network use.
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

echo "validation:"

# Run sync.sh in a throwaway empty dir with the given env; capture rc + output.
v() { # <VAR=val>...
  local out rc tmp; tmp="$(mktemp -d)"
  out="$( cd "$tmp" && env GITHUB_OUTPUT=/dev/null "$@" bash "$SYNC" 2>&1 )"; rc=$?
  rm -rf "$tmp"
  V_OUT="$out"; V_RC="$rc"
}

v INPUT_UPSTREAM_BRANCH=main INPUT_TARGET_BRANCH=main
assert_eq      "missing upstream_repository exits 1" "$V_RC" "1"
assert_contains "  ...with a helpful message" "$V_OUT" "Missing required input: upstream_repository"

v INPUT_UPSTREAM_REPOSITORY=o/r INPUT_TARGET_BRANCH=main
assert_contains "missing upstream_branch rejected" "$V_OUT" "Missing required input: upstream_branch"

v INPUT_UPSTREAM_REPOSITORY=o/r INPUT_UPSTREAM_BRANCH=main
assert_contains "missing target_branch rejected" "$V_OUT" "Missing required input: target_branch"

v INPUT_UPSTREAM_REPOSITORY='owner/repo;rm -rf /' INPUT_UPSTREAM_BRANCH=main INPUT_TARGET_BRANCH=main
assert_eq       "repo slug with shell metachars exits 1" "$V_RC" "1"
assert_contains "  ...flagged as invalid" "$V_OUT" "Invalid upstream_repository"

v INPUT_UPSTREAM_REPOSITORY=o/r INPUT_UPSTREAM_BRANCH='--upload-pack=evil' INPUT_TARGET_BRANCH=main
assert_contains "option-injection upstream_branch rejected" "$V_OUT" "Invalid upstream_branch"

v INPUT_UPSTREAM_REPOSITORY=o/r INPUT_UPSTREAM_BRANCH=main INPUT_TARGET_BRANCH='-X'
assert_contains "option-injection target_branch rejected" "$V_OUT" "Invalid target_branch"

v INPUT_UPSTREAM_REPOSITORY=o/r INPUT_UPSTREAM_BRANCH=main INPUT_TARGET_BRANCH=main INPUT_SYNC_MODE=nuke
assert_contains "unknown sync_mode rejected" "$V_OUT" "Invalid sync_mode"

v INPUT_UPSTREAM_REPOSITORY='ftp://evil/x' INPUT_UPSTREAM_BRANCH=main INPUT_TARGET_BRANCH=main
assert_contains "non-https/file URL scheme rejected" "$V_OUT" "Invalid upstream_repository"

# A valid slug must PASS validation and proceed — here it fails later because
# the throwaway dir is not a git work tree, which proves validation passed.
v INPUT_UPSTREAM_REPOSITORY='octocat/Hello-World' INPUT_UPSTREAM_BRANCH=main INPUT_TARGET_BRANCH=main
assert_contains "valid slug passes validation (reaches work-tree check)" "$V_OUT" "Not inside a git work tree"

exit $((TESTS_FAILED > 0 ? 1 : 0))
