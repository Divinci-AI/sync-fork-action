#!/usr/bin/env bash
# End-to-end tests: run the real sync.sh against local git repos (file://).
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

echo "end-to-end:"

# --- merge: target one behind upstream --------------------------------------
d="$(make_sandbox)"
run_sync "$d" INPUT_SYNC_MODE=merge
assert_eq       "merge: exit 0"                 "$RC" "0"
assert_eq       "merge: has_new_commits=true"   "$(output_val "$GH_OUTPUT" has_new_commits)" "true"
assert_eq       "merge: commit_count=1"         "$(output_val "$GH_OUTPUT" commit_count)" "1"
assert_contains "merge: origin/main gained a.txt" "$(tree_of "$d/origin.git")" "a.txt"
assert_contains "merge: summary written"        "$(cat "$SUMMARY")" "Synced **1** commit"
rm -rf "$d"

# --- no-op: already up to date ----------------------------------------------
d="$(make_sandbox)"
run_sync "$d" INPUT_SYNC_MODE=merge >/dev/null   # first sync brings it level
run_sync "$d" INPUT_SYNC_MODE=merge              # second should be a no-op
assert_eq       "no-op: exit 0"                  "$RC" "0"
assert_eq       "no-op: has_new_commits=false"   "$(output_val "$GH_OUTPUT" has_new_commits)" "false"
assert_eq       "no-op: commit_count=0"          "$(output_val "$GH_OUTPUT" commit_count)" "0"
assert_contains "no-op: 'up to date' reported"   "$OUT" "Already up to date"
rm -rf "$d"

# --- dry_run: reports but does not push -------------------------------------
d="$(make_sandbox)"
before="$(tip_of "$d/origin.git")"
run_sync "$d" INPUT_SYNC_MODE=merge INPUT_DRY_RUN=true
after="$(tip_of "$d/origin.git")"
assert_eq       "dry_run: exit 0"                "$RC" "0"
assert_eq       "dry_run: has_new_commits=true"  "$(output_val "$GH_OUTPUT" has_new_commits)" "true"
assert_eq       "dry_run: origin NOT advanced"   "$after" "$before"
assert_contains "dry_run: announced"             "$OUT" "dry_run=true"
rm -rf "$d"

# --- reset: divergent fork is hard-mirrored to upstream ---------------------
d="$(make_sandbox)"
commit_on "$d/origin.git" mine.txt "fork only" "fork-only commit"   # origin diverges
run_sync "$d" INPUT_SYNC_MODE=reset
assert_eq       "reset: exit 0"                  "$RC" "0"
assert_eq       "reset: origin tip == upstream tip" "$(tip_of "$d/origin.git")" "$(tip_of "$d/upstream.git")"
assert_missing  "reset: fork-only file removed"  "$(tree_of "$d/origin.git")" "mine.txt"
assert_contains "reset: upstream file present"   "$(tree_of "$d/origin.git")" "a.txt"
rm -rf "$d"

# --- rebase: fork commit replayed on top of upstream ------------------------
d="$(make_sandbox)"
commit_on "$d/origin.git" mine.txt "fork only" "fork-only commit"
run_sync "$d" INPUT_SYNC_MODE=rebase
assert_eq       "rebase: exit 0"                 "$RC" "0"
tree="$(tree_of "$d/origin.git")"
assert_contains "rebase: keeps fork file"        "$tree" "mine.txt"
assert_contains "rebase: gains upstream file"    "$tree" "a.txt"
rm -rf "$d"

# --- token never leaks: derived credential is masked, raw token absent ------
d="$(make_sandbox)"
run_sync "$d" INPUT_SYNC_MODE=merge INPUT_GITHUB_TOKEN=supersecrettoken123
assert_contains "token: add-mask emitted for derived cred" "$OUT" "::add-mask::"
assert_missing  "token: raw token never printed"           "$OUT" "supersecrettoken123"
rm -rf "$d"

exit $((TESTS_FAILED > 0 ? 1 : 0))
