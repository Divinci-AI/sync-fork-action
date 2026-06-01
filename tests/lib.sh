#!/usr/bin/env bash
# Tiny zero-dependency test framework + git sandbox helpers for sync.sh.
# Sourced by the test files. Do NOT set -e here: assertions must keep running
# after a failure so we get a full report.

set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SYNC="${REPO_ROOT}/scripts/sync.sh"

# Deterministic git identity for every command in this process — never touches
# the developer's global config.
export GIT_AUTHOR_NAME='Test' GIT_AUTHOR_EMAIL='test@example.com'
export GIT_COMMITTER_NAME='Test' GIT_COMMITTER_EMAIL='test@example.com'
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null
export GIT_TERMINAL_PROMPT=0

TESTS_RUN=0
TESTS_FAILED=0

ok()  { TESTS_RUN=$((TESTS_RUN + 1)); printf '  \033[32m✓\033[0m %s\n' "$1"; }
bad() {
  TESTS_RUN=$((TESTS_RUN + 1)); TESTS_FAILED=$((TESTS_FAILED + 1))
  printf '  \033[31m✗ %s\033[0m\n' "$1"
  [[ -n "${2:-}" ]] && printf '      %s\n' "$2"
  return 0
}

assert_eq()       { if [[ "$2" == "$3" ]];   then ok "$1"; else bad "$1" "expected [$3], got [$2]"; fi; }
assert_contains() { if [[ "$2" == *"$3"* ]]; then ok "$1"; else bad "$1" "[$2] did not contain [$3]"; fi; }
assert_missing()  { if [[ "$2" != *"$3"* ]]; then ok "$1"; else bad "$1" "[$2] unexpectedly contained [$3]"; fi; }

# Build an isolated sandbox and echo its path. Layout:
#   <dir>/upstream.git  bare upstream; main has commits: u0(base) then u1(a.txt)
#   <dir>/origin.git    bare fork remote; main sits at u0 (one behind)
#   <dir>/work          working clone of origin.git (stands in for actions/checkout)
make_sandbox() {
  local d; d="$(mktemp -d)"
  (
    cd "$d" || exit 1
    git init -q -b main upstream-src
    cd upstream-src || exit 1
    echo base > base.txt; git add .; git commit -qm u0
    git clone -q --bare . "$d/upstream.git"
    # origin starts as a copy of upstream@u0
    git clone -q --bare . "$d/origin.git"
    # advance upstream by one commit (u1)
    echo alpha > a.txt; git add .; git commit -qm u1
    git push -q "$d/upstream.git" main
    cd "$d" || exit 1
    git clone -q origin.git work
  ) >/dev/null 2>&1
  echo "$d"
}

# Add a commit on a bare repo's main via a throwaway worktree.
commit_on() { # <bare-repo> <file> <content> <message>
  local bare="$1" file="$2" content="$3" msg="$4" tmp
  tmp="$(mktemp -d)"
  git clone -q "$bare" "$tmp/wc" >/dev/null 2>&1
  ( cd "$tmp/wc" && echo "$content" > "$file" && git add . && git commit -qm "$msg" && git push -q origin main ) >/dev/null 2>&1
  rm -rf "$tmp"
}

# Run the REAL sync.sh inside a sandbox's work clone, syncing from its upstream.
# Usage: run_sync <sandbox> [VAR=val ...]   (extra args become env overrides)
# Sets globals: RC, OUT (combined stdout+stderr), GH_OUTPUT (path), SUMMARY (path)
run_sync() {
  local d="$1"; shift
  # These are globals deliberately read by the test files that source this lib.
  # shellcheck disable=SC2034
  GH_OUTPUT="$(mktemp)"; SUMMARY="$(mktemp)"
  local -a env_args=(
    "INPUT_UPSTREAM_REPOSITORY=file://$d/upstream.git"
    "INPUT_UPSTREAM_BRANCH=main"
    "INPUT_TARGET_BRANCH=main"
    "INPUT_SYNC_MODE=merge"
    "INPUT_DRY_RUN=false"
    "GITHUB_OUTPUT=$GH_OUTPUT"
    "GITHUB_STEP_SUMMARY=$SUMMARY"
  )
  env_args+=("$@")
  # shellcheck disable=SC2034  # OUT/RC are read by the sourcing test files
  OUT="$( cd "$d/work" && env "${env_args[@]}" bash "$SYNC" 2>&1 )"
  # shellcheck disable=SC2034
  RC=$?
}

# Read a key from a GITHUB_OUTPUT file ("key=value" lines).
output_val() { grep -E "^$2=" "$1" | tail -1 | cut -d= -f2-; }

# Tree (sorted filenames) of a bare repo's main.
tree_of() { git -C "$1" ls-tree --name-only main | sort | tr '\n' ' '; }
tip_of()  { git -C "$1" rev-parse main; }
