#!/usr/bin/env bash
#
# sync.sh — sync a fork branch from an upstream repository.
#
# This is the entire implementation of the Sync Fork Action. It is plain bash
# with no dependencies beyond git and coreutils, so it can be audited in one
# read. Inputs arrive as INPUT_* environment variables (set by action.yml) and
# are never interpolated into this file, so a malicious input value cannot be
# executed as shell.
#
# Security model:
#   * Values WE interpolate into git commands (repository, branches) are
#     validated against strict allowlists below to block option/argument
#     injection (e.g. a branch named "--upload-pack=...").
#   * The *_ARGS inputs ARE passed to git unquoted on purpose (so callers can
#     pass multiple flags). They are documented as trusted workflow-author
#     input and must never be derived from untrusted data (issue titles, PR
#     bodies, etc.).
#   * Tokens are sent via an http.extraheader git config value, never embedded
#     in a remote URL, so they cannot leak through `git remote -v` or logs.

set -euo pipefail

# ----------------------------------------------------------------------------
# Helpers
# ----------------------------------------------------------------------------

die() { echo "::error::$*" >&2; exit 1; }
log() { echo "==> $*"; }

# Set the github.com auth header for this repo to the given token.
# Masks the encoded credential so it never appears in logs.
set_github_auth() {
  local token="$1"
  [[ -n "${token}" ]] || return 0
  local encoded
  encoded="$(printf 'x-access-token:%s' "${token}" | base64 | tr -d '\n')"
  echo "::add-mask::${encoded}"
  git config --local "http.https://github.com/.extraheader" "AUTHORIZATION: basic ${encoded}"
}

emit_output() { echo "$1=$2" >> "${GITHUB_OUTPUT:-/dev/null}"; }

# Branch names: allow common ref characters, but reject anything starting with
# '-' (option injection) so they cannot be read as git flags.
valid_ref() { [[ "$1" =~ ^[A-Za-z0-9._/-]+$ ]] && [[ "$1" != -* ]]; }

# ----------------------------------------------------------------------------
# Validate and normalize inputs
# ----------------------------------------------------------------------------

UPSTREAM_BRANCH="${INPUT_UPSTREAM_BRANCH:-}"
TARGET_BRANCH="${INPUT_TARGET_BRANCH:-}"
SYNC_MODE="${INPUT_SYNC_MODE:-merge}"
DRY_RUN="${INPUT_DRY_RUN:-false}"

[[ -n "${INPUT_UPSTREAM_REPOSITORY:-}" ]] || die 'Missing required input: upstream_repository'
[[ -n "${UPSTREAM_BRANCH}" ]] || die 'Missing required input: upstream_branch'
[[ -n "${TARGET_BRANCH}" ]]   || die 'Missing required input: target_branch'

# Resolve the upstream URL. Accept "owner/repo", a full https URL, or a file://
# URL (the last is used by the test suite to sync from a local repo). Patterns
# are held in variables to avoid shell-quoting surprises, and the URL set is
# deliberately conservative — no shell metacharacters are allowed.
url_re='^(https|file)://[A-Za-z0-9._~:/?#@%-]+$'
slug_re='^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$'
if [[ "${INPUT_UPSTREAM_REPOSITORY}" =~ ${url_re} ]]; then
  UPSTREAM_URL="${INPUT_UPSTREAM_REPOSITORY}"
elif [[ "${INPUT_UPSTREAM_REPOSITORY}" =~ ${slug_re} ]]; then
  UPSTREAM_URL="https://github.com/${INPUT_UPSTREAM_REPOSITORY}.git"
else
  die "Invalid upstream_repository: '${INPUT_UPSTREAM_REPOSITORY}'. Use 'owner/repo' or a full https URL."
fi

# valid_ref is a pure predicate meant for use in conditionals (SC2310 N/A).
# shellcheck disable=SC2310
if ! valid_ref "${UPSTREAM_BRANCH}"; then die "Invalid upstream_branch: '${UPSTREAM_BRANCH}'"; fi
# shellcheck disable=SC2310
if ! valid_ref "${TARGET_BRANCH}";   then die "Invalid target_branch: '${TARGET_BRANCH}'"; fi

case "${SYNC_MODE}" in
  merge|rebase|reset) ;;
  *) die "Invalid sync_mode: '${SYNC_MODE}'. Expected merge, rebase, or reset." ;;
esac

# ----------------------------------------------------------------------------
# Configure git
# ----------------------------------------------------------------------------

# Operate on the repository in the workspace. (Run actions/checkout first.)
git rev-parse --is-inside-work-tree >/dev/null 2>&1 \
  || die 'Not inside a git work tree. Run actions/checkout before this action.'

# Local-only identity; no global config is touched.
git config --local user.name  "${INPUT_GIT_USER_NAME:-github-actions[bot]}"
git config --local user.email "${INPUT_GIT_USER_EMAIL:-github-actions[bot]@users.noreply.github.com}"

# Default github.com auth = github_token (used for push, and for upstream
# fetch unless an upstream_token is supplied below).
set_github_auth "${INPUT_GITHUB_TOKEN:-}"

# ----------------------------------------------------------------------------
# Fetch upstream and target
# ----------------------------------------------------------------------------

log "Adding upstream remote: ${UPSTREAM_URL}"
git remote remove upstream >/dev/null 2>&1 || true
git remote add upstream "${UPSTREAM_URL}"

log "Fetching origin/${TARGET_BRANCH}"
git fetch --no-tags origin "${TARGET_BRANCH}"

log "Fetching upstream/${UPSTREAM_BRANCH}"
# If an upstream_token is set, use it just for this fetch, then restore the
# push token. Single auth header at all times — no double-Authorization.
if [[ -n "${INPUT_UPSTREAM_TOKEN:-}" ]]; then
  set_github_auth "${INPUT_UPSTREAM_TOKEN}"
fi
# shellcheck disable=SC2086  # intentional word-splitting of trusted fetch_args
git fetch --no-tags ${INPUT_FETCH_ARGS:-} upstream "${UPSTREAM_BRANCH}"
if [[ -n "${INPUT_UPSTREAM_TOKEN:-}" ]]; then
  set_github_auth "${INPUT_GITHUB_TOKEN:-}"
fi

# Reset our local target branch to match origin exactly, as the base to sync.
git checkout -B "${TARGET_BRANCH}" "origin/${TARGET_BRANCH}"

# ----------------------------------------------------------------------------
# Determine whether there is anything to sync
# ----------------------------------------------------------------------------

UPSTREAM_SHA="$(git rev-parse "upstream/${UPSTREAM_BRANCH}")"
COMMIT_COUNT="$(git rev-list --count "HEAD..upstream/${UPSTREAM_BRANCH}")"

emit_output upstream_sha "${UPSTREAM_SHA}"
emit_output commit_count "${COMMIT_COUNT}"

if [[ "${COMMIT_COUNT}" -eq 0 ]]; then
  log "Already up to date with upstream/${UPSTREAM_BRANCH}. Nothing to sync."
  emit_output has_new_commits false
  {
    echo "### Sync Fork Action"
    echo "Target \`${TARGET_BRANCH}\` is already up to date with \`${INPUT_UPSTREAM_REPOSITORY}@${UPSTREAM_BRANCH}\`."
  } >> "${GITHUB_STEP_SUMMARY:-/dev/null}"
  exit 0
fi

emit_output has_new_commits true
log "Target is behind upstream by ${COMMIT_COUNT} commit(s):"
git --no-pager log --oneline "HEAD..upstream/${UPSTREAM_BRANCH}" | sed 's/^/    /'

# ----------------------------------------------------------------------------
# Dry run stops here
# ----------------------------------------------------------------------------

if [[ "${DRY_RUN}" == "true" ]]; then
  log "dry_run=true — not integrating or pushing."
  {
    echo "### Sync Fork Action (dry run)"
    echo "Would sync **${COMMIT_COUNT}** commit(s) from \`${INPUT_UPSTREAM_REPOSITORY}@${UPSTREAM_BRANCH}\` into \`${TARGET_BRANCH}\`."
  } >> "${GITHUB_STEP_SUMMARY:-/dev/null}"
  exit 0
fi

# ----------------------------------------------------------------------------
# Integrate
# ----------------------------------------------------------------------------

log "Integrating with sync_mode='${SYNC_MODE}'"
case "${SYNC_MODE}" in
  merge)
    # shellcheck disable=SC2086  # intentional word-splitting of trusted merge_args
    git merge --no-edit ${INPUT_MERGE_ARGS:-} "upstream/${UPSTREAM_BRANCH}"
    ;;
  rebase)
    # shellcheck disable=SC2086
    git rebase ${INPUT_MERGE_ARGS:-} "upstream/${UPSTREAM_BRANCH}"
    ;;
  reset)
    git reset --hard "upstream/${UPSTREAM_BRANCH}"
    ;;
  *)
    die "Unreachable: unvalidated sync_mode '${SYNC_MODE}'"
    ;;
esac

# ----------------------------------------------------------------------------
# Push
# ----------------------------------------------------------------------------

PUSH_ARGS="${INPUT_PUSH_ARGS:-}"
# reset and rebase rewrite the target branch's history, so the push back is not
# a fast-forward — add a (lease-guarded) force unless the caller specified one.
if [[ "${SYNC_MODE}" == "reset" || "${SYNC_MODE}" == "rebase" ]] && [[ "${PUSH_ARGS}" != *--force* ]]; then
  PUSH_ARGS="--force-with-lease ${PUSH_ARGS}"
fi

log "Pushing to origin/${TARGET_BRANCH}"
# shellcheck disable=SC2086  # intentional word-splitting of trusted push_args
git push ${PUSH_ARGS} origin "HEAD:${TARGET_BRANCH}"

log "Sync complete."
{
  echo "### Sync Fork Action"
  echo "Synced **${COMMIT_COUNT}** commit(s) from \`${INPUT_UPSTREAM_REPOSITORY}@${UPSTREAM_BRANCH}\` into \`${TARGET_BRANCH}\` (mode: \`${SYNC_MODE}\`)."
  echo ""
  echo "Upstream tip: \`${UPSTREAM_SHA}\`"
} >> "${GITHUB_STEP_SUMMARY:-/dev/null}"
