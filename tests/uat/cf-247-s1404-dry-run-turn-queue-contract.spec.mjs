// Guards: PC-20261130-1413-RELEASE-GATE (S1-Build s1404): the rolled-back migration dry runs take turns without a concurrency group, so no run (a pull-request gate or another lane's rehearsal) is ever cancelled by a newer one; one dry run at a time, in run-id order.
// Pure code contract: the workflow and scripts/ci/dry-run-turn.sh.
import { test, expect } from '@playwright/test';
import fs from 'node:fs';

const wf = fs.readFileSync('.github/workflows/db-migration-dry-run.yml', 'utf8');
const turn = fs.readFileSync('scripts/ci/dry-run-turn.sh', 'utf8');
const gate = wf.slice(wf.indexOf('  dry-run:'), wf.indexOf('  rehearsal:'));
const reh = wf.slice(wf.indexOf('  rehearsal:'));

test('s1404: no workflow concurrency group (a group keeps one pending run and cancels the others)', () => {
  expect(wf).not.toMatch(/^concurrency:/m);
  expect(wf).not.toMatch(/^\s+concurrency:/m);
});

test('s1404: both jobs wait their turn before the pre-flight and the dry run', () => {
  for (const job of [gate, reh]) {
    expect(job).toContain('scripts/ci/dry-run-turn.sh');
    expect(job.indexOf('dry-run-turn.sh')).toBeLessThan(job.indexOf('migration-preflight.mjs'));
    expect(job).toContain('actions: read');
    expect(job).toContain('GH_TOKEN: ${{ github.token }}');
  }
  expect(reh).toContain("if: steps.turn.outputs.go == '1'");
  expect(reh).toContain('REHEARSAL NOT RUN');
});

test('s1404: the turn is first come, first served by run id, with a bounded wait', () => {
  expect(turn).toContain('select(.id < ${GITHUB_RUN_ID})');
  for (const s of ['queued', 'in_progress', 'waiting', 'requested', 'pending']) expect(turn).toContain(s);
  expect(turn).toMatch(/WAIT_LIMIT_SECONDS=.*# fixed:/);
  expect(turn).toContain('exit 1');
  expect(fs.statSync('scripts/ci/dry-run-turn.sh').mode & 0o111).toBeTruthy();
});
