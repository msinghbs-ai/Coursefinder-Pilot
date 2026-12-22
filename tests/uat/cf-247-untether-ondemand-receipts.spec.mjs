// Guards: COORD-S1 releases 63 and 66 item 2, Engine-RunFailsOnAllMissingReceipts. A terminal empty read fails both C23 and the owning run.
import { test } from '@playwright/test'
import assert from 'node:assert/strict'
import { readStatus } from './support/ondemand-r66.mjs'

// S1 fixture seam. Replay each plant on a fresh rolled-back run, then read the persisted
// cycle and run after settlement. The prepared fixture has no other gate failures.
// Keep these observations independent of the expected outcomes below.
const ids = Array.from({ length: 10 }, (_, i) => 'item-' + i)
export const plants = {
  allMissing: { requested: ids, missing: ids, results: [], unaccounted: [] },
  noCallback: { requested: ids, missing: [], results: [], unaccounted: ids },
  mixedMissing: { requested: ids, missing: ids.slice(0, 6), results: [], unaccounted: ids.slice(6) },
  oneMissing: { requested: ['only'], missing: ['only'], results: [], unaccounted: [] },
  complete: { requested: ids, missing: [], results: ids, unaccounted: [] }
}

export function check(name, observed) {
  const plant = plants[name]
  assert.deepEqual(observed.input, plant)
  assert.equal(observed.rolledBack, true)
  assert.equal(observed.run.id, observed.cycle.run_id)
  assert.ok(observed.run.id)
  assert.equal(observed.run.cycle_id, observed.cycle.id)
  assert.ok(observed.cycle.id)
  assert.ok(Array.isArray(observed.completedSteps))
  const c23 = observed.cycle.report.c23
  if (name === 'complete') {
    assert.equal(c23.passed, true)
    assert.equal(observed.run.state, 'done')
    return
  }
  assert.equal(observed.cycle.state, 'held')
  assert.equal(c23.failed, 'NO_READ_RESULT')
  assert.match(observed.cycle.report.stop, /^HELD:NO_READ_RESULT/)
  assert.equal(c23.passed, false, 'terminal zero-result read passed C23')
  assert.equal(observed.run.state, 'failed', 'read failure must propagate to the run')
  assert.equal(observed.admissions, 0)
  assert.equal(observed.publications, 0)
  for (const step of ['admit', 'validate', 'publish'])
    assert.ok(!observed.completedSteps.includes(step), step + ' falsely completed')
}

// Exercise the actual edge status boundary. The database fixtures (s2077 and s2081)
// remain mandatory for persisted C23 and stage outcomes. No synthetic rollback claim.
const statusCases = [
  ['all missing', 'failed', 'HELD:NO_READ_RESULT', 3],
  ['nonempty cohort with no job', 'failed', 'HELD:NO_READ_RESULT', 0],
  ['terminal zero results', 'failed', 'HELD:NO_READ_RESULT', 1],
  ['partial callback', 'running', 'INCOMPLETE_RECEIPT', 0],
  ['successful read with no admission', 'done', null, 0]
]
for (const [name, state, reason, failed] of statusCases) {
  test('request status preserves ' + name, async () => {
    const run = { run_id: 'r', provider_id: 'A', state,
      last_step: { step: 'admit', status: reason ? 'held' : 'done', reason, n_out: 0 } }
    const fees = { admitted: 0, unchanged: 0, failed, receipts: [],
      held_by_reason: reason ? { [reason]: null } : {} }
    const pending = name === 'partial callback'
    const result = await readStatus({ request: 'req-a', settled: !pending,
      state: pending ? 'running' : 'closed', runs: [run],
      universities: [{ provider_id: 'A', run_id: 'r', fields: { fees } }] })
    assert.equal(result.runs.length, 1)
    assert.equal(result.settled, !pending)
    assert.equal(result.runs[0].state, state)
    assert.equal(result.runs[0].last_step.reason, reason)
    const [u] = result.universities
    assert.equal(u.run_id, result.runs[0].run_id)
    assert.equal(u.provider_id, result.runs[0].provider_id)
    assert.equal(u.fields.fees.admitted, 0)
    assert.equal(u.fields.fees.failed, failed)
    assert.deepEqual(u.fields.fees.receipts, [])
    if (reason) assert.equal(u.fields.fees.held_by_reason[reason], null)
  })
}

test('the oracle rejects both halves of the original false success independently', () => {
  const failed = { input: plants.allMissing, rolledBack: true, admissions: 0, publications: 0, completedSteps: [],
    run: { id: 'r', cycle_id: 'c', state: 'failed' },
    cycle: { id: 'c', run_id: 'r', state: 'held', report: { stop: 'HELD:NO_READ_RESULT', c23: { passed: false, failed: 'NO_READ_RESULT' } } } }
  for (const [name, input] of Object.entries(plants)) {
    if (name !== 'complete') check(name, { ...failed, input })
  }
  check('complete', { ...failed, input: plants.complete, run: { ...failed.run, state: 'done' },
    cycle: { id: 'c', run_id: 'r', report: { c23: { passed: true } } } })
  for (const corrupt of [
    x => { x.cycle.report.c23.passed = true },
    x => { x.cycle.report.stop = 'HELD:INCOMPLETE_RECEIPT' },
    x => { x.cycle.report.c23.failed = null },
    x => { x.admissions++ },
    x => { x.publications++ },
    x => { x.run.state = 'done' },
    x => { x.run.state = 'admitting' },
    x => { x.completedSteps.push('validate') },
    x => { x.cycle.run_id = 'other' }
  ]) {
    const x = structuredClone(failed)
    corrupt(x)
    assert.throws(() => check('allMissing', x), assert.AssertionError)
  }
})
