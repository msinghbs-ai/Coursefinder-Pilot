#!/usr/bin/env bash
# CF-247 s1404 (S1-Build, PC-20261130-1413-RELEASE-GATE): one rolled-back dry run at a time, without losing any.
# The workflow used to serialise runs with a GitHub concurrency group. A group keeps at most ONE pending run: each new run replaced the
# pending one and GitHub cancelled it. Hand-started rehearsals (often several a minute) therefore cancelled pull-request gates (Pilot #1802,
# three dry-run runs cancelled) and other lanes' rehearsals (Pilot #1803, twice).
# Now every run is kept and takes its turn here: it waits while any EARLIER run of this workflow (lower run id) is queued or in progress.
# Run ids only increase, so the order is first come, first served and two runs can never wait for each other.
# Runs whose jobs are skipped (a pull request without the live-dry-run label, another label added) finish in seconds and hold no turn for long.
# Exit 0 when it is this run's turn; exit 1 when the wait limit passes (the gate then fails and can be re-run; a rehearsal reports a warning).
set -euo pipefail
: "${GH_TOKEN:?GH_TOKEN is required}" "${GITHUB_REPOSITORY:?}" "${GITHUB_RUN_ID:?}"
WORKFLOW="${DRY_RUN_WORKFLOW:-db-migration-dry-run.yml}"
WAIT_LIMIT_SECONDS="${DRY_RUN_TURN_WAIT_SECONDS:-2400}"   # fixed: CI wait cap (40 min), inside the job's 50-minute time-out
POLL_SECONDS="${DRY_RUN_TURN_POLL_SECONDS:-15}"           # fixed: CI poll interval

earlier_runs() {
  local s
  for s in queued in_progress waiting requested pending; do
    gh api "repos/${GITHUB_REPOSITORY}/actions/workflows/${WORKFLOW}/runs?status=${s}&per_page=100" \
      --jq ".workflow_runs[] | select(.id < ${GITHUB_RUN_ID}) | .id" 2>/dev/null || true
  done | sort -un
}

start=$(date +%s)
while :; do
  ahead="$(earlier_runs | tr '\n' ' ' | sed 's/ $//')"
  if [ -z "$ahead" ]; then
    echo "Dry-run turn: no earlier run is queued or running; run ${GITHUB_RUN_ID} goes now (waited $(( $(date +%s) - start ))s)."
    exit 0
  fi
  if [ $(( $(date +%s) - start )) -ge "$WAIT_LIMIT_SECONDS" ]; then
    echo "::error::Dry-run turn: still waiting for earlier run(s) ${ahead} after ${WAIT_LIMIT_SECONDS}s; re-run this check once they finish."
    exit 1
  fi
  echo "Dry-run turn: waiting for earlier run(s) ${ahead}"
  sleep "$POLL_SECONDS"
done
