// Guards: release 66 item 3, S2 #3972, PC #3976, release 69 §8 and s2081. Request status attributes each outcome and receipt to exactly its own university, field and run.
import { test } from '@playwright/test'
import assert from 'node:assert/strict'
import { readStatus } from './support/ondemand-r66.mjs'

const hold = 'HELD:FIELD_NOT_ON_CONTAINER_ROUTE'
const field = (admitted, held_by_reason, unchanged, failed, ids) => ({
  admitted, held_by_reason, unchanged, failed, receipts: ids.map(receipt_id => ({ receipt_id }))
})
const held = () => field(0, { [hold]: null }, 0, 0, [])
// Each fixture university has one requested key each for links, deadlines and fee
// schedules, with no C1 route. Both have active fees modules.
// Insert unrelated admission 'other-1' for A/intakes in the same time window,
// plus 'other-2' under a different request for B. Neither belongs in these fields.
export const scope = { request: 'req-a', runs: ['run-a', 'run-b'], providers: ['A', 'B'] }
// Synthetic input for the rollback fixture, not a response to compare with itself.
// Each entry is one outcome. Link every planted receipt by exact request/run/item.
export const events = [
  ['A','intakes','admitted','intakes:i1'], ['A','intakes','admitted','intakes:i2'],
  ['A','intakes','held','MANUAL_LOCK'], ['A','intakes','held','PARTIAL_TITLE'],
  ['A','intakes','held','PARTIAL_TITLE'], ['A','intakes','unchanged'], ['A','intakes','failed'],
  ['A','fees','admitted','fees:f1'], ['A','fees','unchanged'],
  ['B','intakes','unchanged'], ['B','intakes','unchanged'], ['B','fees','unchanged'],
  ...scope.providers.flatMap(id => ['links','deadlines','fee_schedules'].map(f => [id,f,'held',hold]))
]
const expected = {
  A: { intakes: field(2, { MANUAL_LOCK: 1, PARTIAL_TITLE: 2 }, 1, 1, ['intakes:i1', 'intakes:i2']),
    fees: field(1, {}, 1, 0, ['fees:f1']), links: held(), deadlines: held(), fee_schedules: held() },
  B: { intakes: field(0, {}, 2, 0, []), fees: field(0, {}, 1, 0, []),
    links: held(), deadlines: held(), fee_schedules: held() }
}

function sorted(xs) {
  assert.ok(Array.isArray(xs))
  return [...xs].sort()
}
export function check(result) {
  const rows = result.universities
  assert.ok(Array.isArray(rows), 'aggregate-only result cannot answer a two-university request')
  assert.deepEqual(sorted(rows.map(u => u.provider_id)), scope.providers)
  for (const u of rows) {
    const want = expected[u.provider_id]
    assert.equal(u.run_id, u.provider_id === 'A' ? 'run-a' : 'run-b')
    assert.deepEqual(Object.keys(u.fields).sort(), Object.keys(want).sort())
    for (const [name, value] of Object.entries(want)) {
      const actual = u.fields[name]
      for (const key of ['admitted', 'unchanged', 'failed']) {
        assert.ok(Number.isSafeInteger(actual[key]) && actual[key] >= 0)
        assert.equal(actual[key], value[key], u.provider_id + '/' + name + '/' + key)
      }
      assert.deepEqual(actual.held_by_reason, value.held_by_reason)
      if (value.admitted) {
        assert.equal(actual.first_fill, 1)
        assert.equal(actual.refreshed, name === 'fees' ? 0 : 1)
        assert.equal(actual.first_fill + actual.refreshed, actual.admitted)
      }
      if ('held' in actual) {
        const counts = Object.values(value.held_by_reason)
        assert.equal(actual.held, counts.includes(null) ? null : counts.reduce((a,b) => a+b, 0))
      }
      assert.ok(Array.isArray(actual.receipts))
      assert.deepEqual(sorted(actual.receipts.map(r => r.receipt_id)), sorted(value.receipts.map(r => r.receipt_id)))
    }
  }
}

// An independent RPC input, never constructed from expected. The adapter verifies transport;
// the s2081 rollback must separately establish that each row was actually written.
const empty = { admitted: 0, held_by_reason: {}, unchanged: 0, failed: 0, receipts: [] }
const route = { ...empty, held_by_reason: { 'HELD:FIELD_NOT_ON_CONTAINER_ROUTE': null } }
const rows = [
  { provider_id: 'A', run_id: 'run-a', shared_read: { jobs: ['shared-a'] }, fields: {
    intakes: { admitted: 2, first_fill: 1, refreshed: 1, unchanged: 1, failed: 1,
      held_by_reason: { PARTIAL_TITLE: 2, MANUAL_LOCK: 1 }, jobs: ['job-i'],
      receipts: [{ receipt_id: 'intakes:i2', course_id: 'c2' }, { receipt_id: 'intakes:i1', course_id: 'c1' }] },
    fees: { ...empty, admitted: 1, first_fill: 1, refreshed: 0, unchanged: 1, jobs: ['job-f'],
      receipts: [{ receipt_id: 'fees:f1', course_id: 'c1' }] },
    links: route, deadlines: route, fee_schedules: route } },
  { provider_id: 'B', run_id: 'run-b', fields: {
    fees: { ...empty, unchanged: 1 }, intakes: { ...empty, unchanged: 2 },
    links: route, deadlines: route, fee_schedules: route } }
]

test('s2081 status preserves two run identities, null holds, shared jobs and exact field receipts', async () => {
  for (const settled of [false, true]) {
    const out = await readStatus({ request: scope.request, state: settled ? 'closed' : 'running', settled,
      universities: rows, runs: rows.map(({ provider_id, run_id }) => ({ provider_id, run_id })) })
    assert.deepEqual(out.runs.map(r => [r.run_id, r.provider_id]).sort(), [['run-a','A'], ['run-b','B']])
    check(out)
    const [a] = out.universities
    assert.deepEqual(a.shared_read.jobs, ['shared-a'])
    assert.deepEqual(a.fields.fees.jobs, ['job-f'])
    assert.deepEqual(a.fields.intakes.jobs, ['job-i'])
    assert.deepEqual(a.fields.intakes.receipts.map(r => [r.receipt_id, r.course_id]).sort(),
      [['intakes:i1','c1'], ['intakes:i2','c2']])
    assert.deepEqual([a.fields.intakes.first_fill, a.fields.intakes.refreshed], [1,1])
    assert.deepEqual([a.fields.fees.first_fill, a.fields.fees.refreshed], [1,0])
  }
})

test('the oracle rejects incomplete, crossed and inflated per-field reports', () => {
  const good = { universities: rows }
  check(good)
  for (const alter of [
    ([a]) => { delete a.fields.links },
    ([a]) => { a.run_id = 'run-b' },
    ([a]) => { a.fields.links.held_by_reason[hold] = 0 },
    ([a]) => { a.fields.fees.receipts[0].receipt_id = 'job-f' },
    ([a,b]) => { b.provider_id = a.provider_id },
    ([a]) => { a.fields.fees.admitted = '1' },
    ([a]) => { a.fields.fees.first_fill = 0 },
    ([a]) => { a.fields.intakes.receipts[1].receipt_id = 'other-1' },
    ([a]) => { a.fields.intakes.receipts[1].receipt_id = 'intakes:i2' },
    ([a]) => { a.fields.intakes.held_by_reason = { UNKNOWN: 3 } },
    ([a]) => { a.fields.intakes.failed = 0 },
    ([a,b]) => { b.fields.fees = a.fields.fees },
    ([a]) => { a.fields.links.held_by_reason = {} }
  ]) {
    const x = structuredClone(good)
    alter(x.universities)
    assert.throws(() => check(x), assert.AssertionError)
  }
  assert.throws(() => check({ fields: expected.A }), assert.AssertionError)
})
