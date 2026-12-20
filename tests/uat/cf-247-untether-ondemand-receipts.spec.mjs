// Guards: COORD-S1 releases 63 and 66 item 2, Engine-RunFailsOnAllMissingReceipts. A terminal empty read fails both C23 and the owning run.
import { test } from '@playwright/test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'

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

function check(name, observed) {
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
  assert.equal(c23.passed, false, 'terminal zero-result read passed C23')
  assert.equal(observed.run.state, 'failed', 'read failure must propagate to the run')
  assert.equal(observed.admissions, 0)
  assert.equal(observed.publications, 0)
  for (const step of ['admit', 'validate', 'publish'])
    assert.ok(!observed.completedSteps.includes(step), step + ' falsely completed')
}

for (const name of Object.keys(plants)) {
  test('C23 and run state after terminal read: ' + name, () => {
    const ledger = JSON.parse(readFileSync('tests/fixtures/ondemand-r66/receipts.json', 'utf8'))
    check(name, ledger[name])
  })
}

test('the oracle rejects both halves of the original false success independently', () => {
  const failed = { input: plants.allMissing, rolledBack: true, admissions: 0, publications: 0, completedSteps: [],
    run: { id: 'r', cycle_id: 'c', state: 'failed' },
    cycle: { id: 'c', run_id: 'r', report: { c23: { passed: false } } } }
  check('allMissing', failed)
  for (const corrupt of [
    x => { x.cycle.report.c23.passed = true },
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
