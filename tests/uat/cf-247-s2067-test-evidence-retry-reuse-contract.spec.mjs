// Guards: Engine-TestEvidenceRetryReuse (Platform Admin 19 Dec 2026 16:07 AEDT, V743-CI-RETRY-01, admin #3858): an automatic re-run of a cancelled Test
// evidence run reuses the passing executed bundle of a different successful run of the same workflow for the same repository, pull request, head and
// base; a person's re-run, workflow_dispatch, the full-suite-evidence label and every uncertain, stale, changed, incomplete or failed case run the full
// suite; the dependency fingerprint, final release, governance, build and parity checks are unchanged.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import { execFileSync } from 'node:child_process'
import { decideRetryReuse, RETRY_BOT } from '../../scripts/test-evidence-lib.mjs'

const SHA = 'b'.repeat(40), BASE = 'a'.repeat(40), REPO = 'owner/repo'
const ev = (over = {}) => ({
  schema: 1, kind: 'executed', complete: true, incompleteReasons: [], result: 'pass',
  source: { repository: REPO, sha: SHA, prNumber: 7, baseSha: BASE }, ci: { runId: '111' },
  fingerprint: { schema: 1, value: 'f' }, suite: { totals: { total: 10, passed: 10, failed: 0, skipped: 0, flaky: 0 }, unexplainedSkips: [] },
  build: { result: 'pass' }, releaseContract: { result: 'pass' }, parity: { outcome: 'pass' }, finalChecks: { result: 'pass' },
  files: { 'results.json': 'd1' }, ...over })
const ok = { event: 'pull_request', attempt: '2', triggeringActor: RETRY_BOT, labelled: 'false', candidate: { repo: REPO, pr: '7', sha: SHA, base: BASE }, thisRunId: '222',
  prior: { evidence: ev(), files: { 'results.json': 'd1' } } }
const no = (over, re) => { const d = decideRetryReuse({ ...ok, ...over }); expect(d.allowed, JSON.stringify(over).slice(0, 120)).toBe(false); expect(d.reasons.join(' ')).toMatch(re) }

test('an automatic retry reuses the verified executed bundle of a different successful run of the same head', () => {
  const d = decideRetryReuse(ok)
  expect(d).toEqual({ allowed: true, reasons: [], fromRunId: '111' })
})

test('deliberate runs always run the full suite: first attempt, a person\'s re-run, workflow_dispatch, the full-suite-evidence label', () => {
  no({ attempt: '1' }, /first attempt/)
  no({ triggeringActor: 'a-person' }, /not proven automatic: re-run by a-person/)
  no({ triggeringActor: '' }, /not proven automatic/)
  no({ event: 'workflow_dispatch' }, /not an automatic pull request run/)
  no({ labelled: 'true' }, /full-suite-evidence/)
})

test('every changed, stale, incomplete or failed bundle refuses reuse (negative controls)', () => {
  const p = (o, files = { 'results.json': 'd1' }) => ({ prior: { evidence: ev(o), files } })
  no({ prior: null }, /no other successful executed run/)
  no(p({ source: { repository: REPO, sha: 'c'.repeat(40), prNumber: 7, baseSha: BASE } }), /another commit/)
  no(p({ source: { repository: REPO, sha: SHA, prNumber: 8, baseSha: BASE } }), /another pull request/)
  no(p({ source: { repository: REPO, sha: SHA, prNumber: 7, baseSha: 'd'.repeat(40) } }), /another base/)
  no(p({ source: { repository: 'x/y', sha: SHA, prNumber: 7, baseSha: BASE } }), /another repository/)
  no(p({ ci: { runId: '222' } }), /not from a different run/)
  no(p({ kind: 'reused' }), /only an executed bundle/)
  no(p({ result: 'fail' }), /result is fail/)
  no(p({ complete: false, incompleteReasons: ['x'] }), /incomplete/)
  no(p({ parity: { outcome: 'missing' } }), /parity outcome is missing/)
  no(p({}, { 'results.json': 'tampered' }), /digest/)
})

test('the plan job tries retry reuse only on an automatic pull_request re-run without the label, and keeps the full path and the final checks', () => {
  const wf = fs.readFileSync('.github/workflows/test-evidence.yml', 'utf8')
  expect(wf).toContain('if [ "${{ github.event_name }}" = pull_request ] && [ "${{ github.run_attempt }}" -gt 1 ] && [ "${{ steps.ctx.outputs.labelled }}" != true ]; then')
  expect(wf).toContain('actions/runs/${{ github.run_id }}/attempts/${{ github.run_attempt }}')
  expect(wf).toContain('event=pull_request&status=success')
  expect(wf).toContain('.id != ${{ github.run_id }}')
  expect(wf).toContain('node scripts/test-evidence.mjs retry-check --dir prior')
  expect(wf).toContain('node scripts/test-evidence.mjs verify prior')
  expect(wf).toContain('node scripts/test-evidence.mjs plan --candidate $SHA')  // the fingerprint decision still runs on the reused bundle
  expect(wf).toContain('cancel-in-progress: true')                               // a new push still cancels older work
  const merge = fs.readFileSync('scripts/ci/auto-merge.sh', 'utf8')
  expect(merge).toContain('[ -z "$cancelled" ]')                                 // an unresolved cancellation is never green
})

test('auto-merge re-runs, once, the latest cancelled run of a workflow with nothing running, even beside a later passing run', () => {
  const merge = fs.readFileSync('scripts/ci/auto-merge.sh', 'utf8')
  const m = merge.match(/--jq '(\.workflow_runs \| group_by\(\.workflow_id\)\[\][\s\S]*?\$l\.id)'/)
  expect(m).not.toBeNull()
  const runs = { workflow_runs: [
    { id: 1, workflow_id: 9, status: 'completed', conclusion: 'cancelled', created_at: '2026-01-01T00:00:00Z' },
    { id: 2, workflow_id: 9, status: 'completed', conclusion: 'success', created_at: '2026-01-01T00:01:00Z' },
    { id: 3, workflow_id: 8, status: 'in_progress', conclusion: null, created_at: '2026-01-01T00:00:00Z' },
    { id: 4, workflow_id: 8, status: 'completed', conclusion: 'cancelled', created_at: '2026-01-01T00:00:00Z' },
    { id: 5, workflow_id: 7, status: 'completed', conclusion: 'skipped', created_at: '2026-01-01T00:00:00Z' },
    { id: 6, workflow_id: 6, status: 'completed', conclusion: 'success', created_at: '2026-01-01T00:00:00Z' }] }
  const out = execFileSync('jq', [m[1].replace(/\s+/g, ' ')], { input: JSON.stringify(runs) }).toString().trim().split('\n').filter(Boolean)
  expect(out).toEqual(['1'])                                                      // not a running workflow, not skipped, not a clean pass
  expect(merge).toContain('case " $RERUN " in *" $id "*) continue ;; esac')        // once each
})

// #3858 correction (PC-V743-AU53-36, 19 Dec 2026): the step shell is bash -e without pipefail, so the retry decision's own exit status must decide.
// The exact retry block of the plan job is run under bash -e with stub gh and node: a refusal (exit 1) runs the full suite even when the bundle verifies;
// the old "| tee" form is replayed to show it would have reused the refused bundle.
const runRetryBlock = (block, { checkExit, verifyExit, actor = 'github-actions[bot]', attempt = '2' }) => {
  const dir = fs.mkdtempSync('/tmp/s2067-retry-')
  fs.mkdirSync(`${dir}/bin`)
  fs.writeFileSync(`${dir}/bin/gh`, `#!/bin/bash
case "$*" in
  *"/attempts/"*) echo "${actor}" ;;
  *"actions/runs?head_sha="*) echo "111" ;;
  "run download"*) mkdir -p prior; echo '{}' > prior/evidence.json ;;
esac
exit 0
`, { mode: 0o755 })
  fs.writeFileSync(`${dir}/bin/node`, `#!/bin/bash
case "$*" in
  *" retry-check "*) echo '{"allowed":${checkExit === 0},"reasons":["stub"]}'; exit ${checkExit} ;;
  *" verify "*) exit ${verifyExit} ;;
esac
exit 0
`, { mode: 0o755 })
  const script = block
    .replaceAll('${{ github.event_name }}', 'pull_request').replaceAll('${{ github.run_attempt }}', attempt)
    .replaceAll('${{ steps.ctx.outputs.labelled }}', 'false').replaceAll('${{ github.run_id }}', '222')
    .replaceAll('${{ steps.ctx.outputs.pr }}', '7').replaceAll('${{ steps.ctx.outputs.base }}', 'base')
  fs.writeFileSync(`${dir}/step.sh`, `set -e\nREPO=o/r\nSHA=abc\nGITHUB_WORKFLOW="Test evidence"\nFOUND=\nmkdir -p prior\n${script}\necho "FOUND=$FOUND"\n`)
  return execFileSync('bash', ['-e', `${dir}/step.sh`], { cwd: dir, env: { ...process.env, PATH: `${dir}/bin:${process.env.PATH}` } }).toString()
}
const retryBlock = () => {
  const wf = fs.readFileSync('.github/workflows/test-evidence.yml', 'utf8')
  const a = wf.indexOf('          if [ "${{ github.event_name }}" = pull_request ] && [ "${{ github.run_attempt }}" -gt 1 ]')
  const b = wf.indexOf('          [ -z "$FOUND" ] && { rm -rf prior; mkdir -p prior; }', a)
  expect(a).toBeGreaterThan(0)
  expect(b).toBeGreaterThan(a)
  return wf.slice(a, b)
}

test('#3858: the retry decision exit status decides under bash -e without pipefail (real step text, stub gh and node)', () => {
  const block = retryBlock()
  expect(block).not.toContain('| tee retry.json')
  expect(block).toContain('--this-run "${{ github.run_id }}" > retry.json && node scripts/test-evidence.mjs verify prior')
  expect(runRetryBlock(block, { checkExit: 1, verifyExit: 0 })).toContain('FOUND=\n')            // refused: the full suite runs
  expect(runRetryBlock(block, { checkExit: 1, verifyExit: 0 })).toContain('Retry reuse refused')
  expect(runRetryBlock(block, { checkExit: 0, verifyExit: 1 })).toContain('FOUND=\n')            // allowed but the bundle does not verify
  expect(runRetryBlock(block, { checkExit: 0, verifyExit: 0 })).toContain('FOUND=abc\n')         // allowed and verified: reuse
  expect(runRetryBlock(block, { checkExit: 0, verifyExit: 0, attempt: '1' })).toContain('FOUND=\n') // first attempt: the block does not run
  // the old form: the refusal is swallowed by tee, so a refused bundle would have been reused
  const old = block.replace('--this-run "${{ github.run_id }}" > retry.json && node', '--this-run "${{ github.run_id }}" | tee retry.json && node')
  expect(old).not.toBe(block)
  expect(runRetryBlock(old, { checkExit: 1, verifyExit: 0 })).toContain('FOUND=abc\n')
})
