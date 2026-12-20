// Guards: release 66 item 3, S2 #3972, PC #3976. Request status attributes each outcome and receipt to exactly its own university, field and run.
import { test } from '@playwright/test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'

const hold = 'HELD:FIELD_NOT_ON_CONTAINER_ROUTE'
const field = (admitted, held_by_reason, unchanged, failed, ids) => ({
  admitted, held_by_reason, unchanged, failed, receipts: ids.map(receipt_id => ({ receipt_id }))
})
const held = () => field(0, { [hold]: 1 }, 0, 0, [])
// Each fixture university has one requested key each for links, deadlines and fee
// schedules, with no C1 route. Both have active fees modules.
// Insert unrelated admission 'other-1' for A/intakes in the same time window,
// plus 'other-2' under a different request for B. Neither belongs in these fields.
export const scope = { request: 'req-a', runs: ['run-a', 'run-b'], providers: ['A', 'B'] }
// Synthetic input for the rollback fixture, not a response to compare with itself.
// Each entry is one outcome. Link every planted receipt by exact request/run/item.
export const events = [
  ['A','intakes','admitted','i1'], ['A','intakes','admitted','i2'],
  ['A','intakes','held','MANUAL_LOCK'], ['A','intakes','held','PARTIAL_TITLE'],
  ['A','intakes','held','PARTIAL_TITLE'], ['A','intakes','unchanged'], ['A','intakes','failed'],
  ['A','fees','admitted','f1'], ['A','fees','unchanged'],
  ['B','intakes','unchanged'], ['B','intakes','unchanged'], ['B','fees','unchanged'],
  ...scope.providers.flatMap(id => ['links','deadlines','fee_schedules'].map(f => [id,f,'held',hold]))
]
const expected = {
  A: { intakes: field(2, { MANUAL_LOCK: 1, PARTIAL_TITLE: 2 }, 1, 1, ['i1', 'i2']),
    fees: field(1, {}, 1, 0, ['f1']), links: held(), deadlines: held(), fee_schedules: held() },
  B: { intakes: field(0, {}, 2, 0, []), fees: field(0, {}, 1, 0, []),
    links: held(), deadlines: held(), fee_schedules: held() }
}

function sorted(xs) {
  assert.ok(Array.isArray(xs))
  return [...xs].sort()
}
function check(result) {
  const rows = result.universities
  assert.ok(Array.isArray(rows), 'aggregate-only result cannot answer a two-university request')
  assert.deepEqual(sorted(rows.map(u => u.provider_id)), scope.providers)
  for (const u of rows) {
    const want = expected[u.provider_id]
    assert.deepEqual(Object.keys(u.fields).sort(), Object.keys(want).sort())
    for (const [name, value] of Object.entries(want)) {
      const actual = u.fields[name]
      for (const key of ['admitted', 'unchanged', 'failed']) {
        assert.ok(Number.isSafeInteger(actual[key]) && actual[key] >= 0)
        assert.equal(actual[key], value[key], u.provider_id + '/' + name + '/' + key)
      }
      assert.deepEqual(actual.held_by_reason, value.held_by_reason)
      if ('held' in actual) assert.equal(actual.held, Object.values(value.held_by_reason).reduce((a,b) => a+b, 0))
      assert.ok(Array.isArray(actual.receipts))
      assert.deepEqual(sorted(actual.receipts.map(r => r.receipt_id)), sorted(value.receipts.map(r => r.receipt_id)))
    }
  }
}

test('request status preserves exact scope, reason counts, typed holds and receipt ownership', () => {
  // S1 supplies a sanitised rolled-back fixture transcript. Map synthetic IDs consistently.
  const x = JSON.parse(readFileSync('tests/fixtures/ondemand-r66/fields.json', 'utf8'))
  assert.equal(x.rolledBack, true)
  assert.deepEqual(x.scope, scope)
  assert.deepEqual(x.input, events)
  assert.deepEqual(sorted(x.unrelatedReceipts), ['other-1', 'other-2'])
  assert.equal(x.status.requests.length, 1)
  const request = x.status.requests[0]
  assert.equal(request.request, scope.request)
  assert.deepEqual(sorted(request.runs.map(r => r.run_id)), scope.runs)
  assert.deepEqual(request.runs.map(r => [r.run_id, r.provider_id]).sort(), [['run-a','A'], ['run-b','B']])
  check(request.result)
})

test('the oracle rejects incomplete, crossed and inflated per-field reports', () => {
  const good = { universities: scope.providers.map(provider_id => ({ provider_id, fields: expected[provider_id] })) }
  check(good)
  for (const alter of [
    ([a]) => { delete a.fields.links },
    ([a,b]) => { b.provider_id = a.provider_id },
    ([a]) => { a.fields.fees.admitted = '1' },
    ([a]) => { a.fields.intakes.receipts[1].receipt_id = 'other-1' },
    ([a]) => { a.fields.intakes.receipts[1].receipt_id = 'i1' },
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
