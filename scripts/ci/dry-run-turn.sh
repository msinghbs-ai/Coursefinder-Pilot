#!/usr/bin/env bash
# CF-247 s1404 (S1-Build, PC-20261130-1413-RELEASE-GATE): one rolled-back dry run at a time, without losing any.
# The workflow used to serialise runs with a GitHub concurrency group. A group keeps at most ONE pending run: each new run replaced the
# pending one and GitHub cancelled it. Hand-started rehearsals (often several a minute) therefore cancelled pull-request gates (Pilot #1802,
# three dry-run runs cancelled) and other lanes' rehearsals (Pilot #1803, twice).
# Now every run is kept and takes its turn here: it waits while any EARLIER run of this workflow (lower run id) is queued or in progress.
# Run ids only increase, so the order is first come, first served and two runs can never wait for each other.
# Runs whose jobs are skipped (a pull request without the live-dry-run label, another label added) finish in seconds and hold no turn for long.
# CF-247 s2262 (CI-TurnSkipJoblessQueued, COORD-S1 releases 429 §3 and 430 §2): GitHub can leave a run queued with no job at all (run 52473725115,
# 29 Dec 2026: created 18:33, its job only at 19:05), and it then held every later run's turn. An earlier run that is still queued, has no job and
# was started longer ago than JOBLESS_SECONDS is passed over: no job means it is not waiting here and is not touching the database.
# One run at a time still holds. A passed-over run that gets its job later waits, before it goes, for any LATER run that already took its turn
# (its turn step is finished and the run is not). It never waits for a later run that is itself still waiting, so two runs cannot wait for each
# other. A run that was itself passed over (its job came later than JOBLESS_SECONDS) first waits one poll, so a turn taken at that moment shows.
# When the jobs of a run cannot be read, the run is waited for as before.
# Exit 0 when it is this run's turn; exit 1 when the wait limit passes (the gate then fails and can be re-run; a rehearsal reports a warning).
set -euo pipefail
: "${GH_TOKEN:?GH_TOKEN is required}" "${GITHUB_REPOSITORY:?}" "${GITHUB_RUN_ID:?}"
WORKFLOW="${DRY_RUN_WORKFLOW:-db-migration-dry-run.yml}"
WAIT_LIMIT_SECONDS="${DRY_RUN_TURN_WAIT_SECONDS:-2400}"   # fixed: CI wait cap (40 min), inside the job's 50-minute time-out
POLL_SECONDS="${DRY_RUN_TURN_POLL_SECONDS:-15}"           # fixed: CI poll interval
JOBLESS_SECONDS="${DRY_RUN_TURN_JOBLESS_SECONDS:-1800}"   # setting: repository variable DRY_RUN_TURN_JOBLESS_SECONDS (release 429 §3: 30 minutes)
case "$JOBLESS_SECONDS" in ''|*[!0-9]*) echo "::error::DRY_RUN_TURN_JOBLESS_SECONDS is not a whole number: ${JOBLESS_SECONDS}"; exit 1;; esac
RUNS="repos/${GITHUB_REPOSITORY}/actions/runs"

# true when the queued run $1 has no job and was started longer ago than the setting; false whenever that cannot be read
jobless() {
  local began jobs
  began="$(gh api "${RUNS}/$1" --jq 'select(.status == "queued") | (.run_started_at // .created_at) | fromdateiso8601' 2>/dev/null)" || return 1
  [[ "$began" =~ ^[0-9]+$ ]] || return 1
  [ $(( $(date +%s) - began )) -ge "$JOBLESS_SECONDS" ] || return 1
  jobs="$(gh api "${RUNS}/$1/jobs" --jq '.total_count' 2>/dev/null)" || return 1
  [ "$jobs" = 0 ]
}

# later runs that already took their turn: in progress, with a finished turn step
later_running() {
  local id
  for id in $(gh api "repos/${GITHUB_REPOSITORY}/actions/workflows/${WORKFLOW}/runs?status=in_progress&per_page=100" \
      --jq ".workflow_runs[] | select(.id > ${GITHUB_RUN_ID}) | .id" 2>/dev/null || true); do
    gh api "${RUNS}/${id}/jobs" --jq ".jobs[] | select(.status == \"in_progress\") | .steps[]
      | select((.name | test(\"^Wait for .*turn\")) and .status == \"completed\" and .conclusion == \"success\") | ${id}" 2>/dev/null || true
  done | sort -un
}

earlier_runs() {
  local s
  for s in queued in_progress waiting requested pending; do
    gh api "repos/${GITHUB_REPOSITORY}/actions/workflows/${WORKFLOW}/runs?status=${s}&per_page=100" \
      --jq ".workflow_runs[] | select(.id < ${GITHUB_RUN_ID}) | .id" 2>/dev/null || true
  done | sort -un
}

start=$(date +%s)
own="$(gh api "${RUNS}/${GITHUB_RUN_ID}" --jq '(.run_started_at // .created_at) | fromdateiso8601' 2>/dev/null || true)"
if [[ "$own" =~ ^[0-9]+$ ]] && [ $(( start - own )) -ge "$JOBLESS_SECONDS" ]; then sleep "$POLL_SECONDS"; fi
while :; do
  ahead=""; passed=""
  for id in $(earlier_runs); do
    if jobless "$id"; then passed="${passed:+$passed }$id"; else ahead="${ahead:+$ahead }$id"; fi
  done
  for id in $(later_running); do ahead="${ahead:+$ahead }$id"; done
  if [ -z "$ahead" ]; then
    if [ -n "$passed" ]; then echo "::notice::Dry-run turn: passed over queued run(s) with no job for ${JOBLESS_SECONDS}s or more: ${passed}"; fi
    echo "Dry-run turn: no earlier run is queued or running; run ${GITHUB_RUN_ID} goes now (waited $(( $(date +%s) - start ))s)."
    exit 0
  fi
  if [ $(( $(date +%s) - start )) -ge "$WAIT_LIMIT_SECONDS" ]; then
    echo "::error::Dry-run turn: still waiting for run(s) ${ahead} after ${WAIT_LIMIT_SECONDS}s; re-run this check once they finish."
    exit 1
  fi
  echo "Dry-run turn: waiting for run(s) ${ahead}"
  sleep "$POLL_SECONDS"
done
