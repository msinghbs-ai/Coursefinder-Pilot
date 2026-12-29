// Guards: CF-247 s2262 CI-TurnSkipJoblessQueued (COORD-S1 releases 429 §3 and 430 §2): a queued database run that has had no job for the set time does not hold the turn; every other earlier run still does; two runs never go at once and never wait for each other.
// Runs scripts/ci/dry-run-turn.sh itself against a stand-in for the GitHub API (a `gh` on the PATH that answers from a JSON file); no network, no database.
import { test, expect } from '@playwright/test'
import { spawnSync } from 'node:child_process'
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'

const GH = `#!/usr/bin/env bash
# gh api <path> --jq <filter>, answered from $GH_STATE
p="$2"; f="$4"; s="$GH_STATE"
case "$p" in
  */workflows/*/runs\\?status=*) st="\${p#*status=}"; st="\${st%%&*}"; jq --arg st "$st" '{workflow_runs: [.runs[] | select(.status == $st)]}' "$s" | jq -r "$f";;
  */actions/runs/*/jobs) id="\${p%/jobs}"; id="\${id##*/}"; jq -e --argjson id "$id" '.runs[] | select(.id == $id) | select(.unreadable | not) | {total_count: (.jobs | length), jobs: .jobs}' "$s" > "$s.out" || exit 1; jq -r "$f" "$s.out";;
  */actions/runs/*) id="\${p##*/}"; jq --argjson id "$id" '.runs[] | select(.id == $id)' "$s" | jq -r "$f";;
  *) exit 1;;
esac
`
const ago = (min) => new Date(Date.now() - min * 60000).toISOString().replace(/\.\d+Z$/, 'Z')
const job = (turn) => ({ status: 'in_progress', steps: [{ name: 'Set up job', status: 'completed', conclusion: 'success' },
  { name: 'Wait for the dry-run turn (one database run at a time)', status: turn ? 'completed' : 'in_progress', conclusion: turn ? 'success' : null }] })
const run = (id, status, min, jobs, extra = {}) => ({ id, status, created_at: ago(min), run_started_at: ago(min), jobs, ...extra })

function turn(runs, env = {}) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 's2262-'))
  fs.writeFileSync(path.join(dir, 'gh'), GH, { mode: 0o755 })
  fs.writeFileSync(path.join(dir, 'state.json'), JSON.stringify({ runs }))
  const r = spawnSync('bash', ['scripts/ci/dry-run-turn.sh'], { encoding: 'utf8', timeout: 30000, env: { ...process.env, PATH: `${dir}:${process.env.PATH}`, GH_STATE: path.join(dir, 'state.json'),
    GH_TOKEN: 'none', GITHUB_REPOSITORY: 'o/r', GITHUB_RUN_ID: '200', DRY_RUN_WORKFLOW: 'db-integration-test.yml', DRY_RUN_TURN_WAIT_SECONDS: '0', DRY_RUN_TURN_POLL_SECONDS: '0', ...env } })
  fs.rmSync(dir, { recursive: true, force: true })
  return { code: r.status, out: r.stdout + r.stderr }
}
const me = run(200, 'in_progress', 1, [job(false)])

test('a queued run with no job past the set time is passed over and named; the setting decides the time', () => {
  const r = turn([run(100, 'queued', 31, []), me])
  expect(r.code).toBe(0)
  expect(r.out).toContain('passed over queued run(s) with no job for 1800s or more: 100')
  expect(turn([run(100, 'queued', 31, []), me], { DRY_RUN_TURN_JOBLESS_SECONDS: '3600' }).code).toBe(1)
  expect(turn([run(100, 'queued', 11, []), me], { DRY_RUN_TURN_JOBLESS_SECONDS: '600' }).code).toBe(0)
  expect(turn([me], { DRY_RUN_TURN_JOBLESS_SECONDS: 'soon' }).code).toBe(1)
})

test('every other earlier run still holds the turn: a new queued run, one with a job, one in progress, one whose jobs cannot be read', () => {
  expect(turn([me]).code).toBe(0)
  for (const r of [run(100, 'queued', 5, []), run(100, 'queued', 31, [{ status: 'queued', steps: [] }]), run(100, 'in_progress', 31, []), run(100, 'in_progress', 31, [job(true)]),
    run(100, 'waiting', 31, []), run(100, 'queued', 31, [], { unreadable: true })]) {
    const t = turn([r, me])
    expect(t.code, JSON.stringify(r)).toBe(1)
    expect(t.out).toContain('still waiting for run(s) 100')
  }
  // two waiting behind a jobless run: the older of the two goes, the younger waits for it
  expect(turn([run(100, 'queued', 31, []), run(150, 'in_progress', 2, [job(false)]), me]).code).toBe(1)
})

test('a passed-over run that gets its job later waits for the later run that took its turn, and not for one still waiting', () => {
  const late = run(200, 'in_progress', 33, [job(false)])
  const busy = turn([late, run(300, 'in_progress', 10, [job(true)])])
  expect(busy.code).toBe(1)
  expect(busy.out).toContain('still waiting for run(s) 300')
  expect(turn([late, run(300, 'in_progress', 10, [job(false)])]).code).toBe(0)
  expect(turn([late, run(300, 'completed', 10, [])]).code).toBe(0)
})

test('both workflows give the setting to every turn step, and each turn step keeps the name the script reads', () => {
  for (const [file, n] of [['db-integration-test.yml', 1], ['db-migration-dry-run.yml', 2]]) {
    const wf = fs.readFileSync(`.github/workflows/${file}`, 'utf8')
    expect(wf.match(/scripts\/ci\/dry-run-turn\.sh$|if ! scripts\/ci\/dry-run-turn\.sh; then/gm)).toHaveLength(n)
    expect(wf.match(/DRY_RUN_TURN_JOBLESS_SECONDS: \$\{\{ vars\.DRY_RUN_TURN_JOBLESS_SECONDS \|\| '1800' \}\}/g)).toHaveLength(n)
    expect(wf.match(/^\s+- name: Wait for .*turn/gm)).toHaveLength(n)
  }
})
