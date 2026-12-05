#!/usr/bin/env bash
# CF-247 s1677 (S2-Build, 6 Dec 2026; COORD-20261206-213): run by scripts/ci/auto-merge.sh (PRE_MERGE_CHECK) just before it merges a pull request
# that adds a migration. It checks the pull request's head against main as it is at that moment with the migration pre-flight, so a migration
# whose md5 pre-check targets a function main replaced after the branch split (check 7), or whose version is no longer above main, is refused
# before the merge rather than at Deploy on merge. Needs PR (and HEAD_SHA, the head the checks were read on); reads git only.
set -euo pipefail
: "${PR:?}"
git fetch -q --no-tags origin +refs/heads/main:refs/remotes/origin/main "+refs/pull/$PR/head:refs/remotes/pr/$PR"
node scripts/ci/migration-preflight.mjs --base origin/main --head "${HEAD_SHA:-refs/remotes/pr/$PR}"
