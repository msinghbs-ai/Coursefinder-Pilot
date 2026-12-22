// Guards: UNTETHER-01 Gate A, COORD-S1 releases 56 and 58, shared chain closure and one class per identity
import { test } from '@playwright/test'
import assert from 'node:assert/strict'
import { buildInventory, CLASSES, loadRules, readSnapshot, toCsvRows } from '../../scripts/untether-inventory.mjs'

// Independent fixture manifest. The sample's fee reader reaches the table on hop three.
// The second chain starts at a shared validator. Neither chain owns the shared rows.
const repo = { edges: [], edgeText: {}, sharedText: '', srcFiles: [],
  specFiles: [{ file: 'tests/uat/shared.spec.mjs', text: '// Guards: fixture\nd74_check_v1' }],
  guideFiles: [{ file: 'src/guide/shared.js', text: 'd74_check_v1' }] }
const fees = { id: 'fees', label: 'Fees', roots: ['fee_reader_one_uni_v1'], evidence: 'sample fee reader' }
const intake = { id: 'intakes', label: 'Intakes', roots: ['d74_check_v1'], evidence: 'shared validator fixture' }
const snapshot = () => readSnapshot('tests/fixtures/untether/snapshot.sample.json')
function build(chains, snap = snapshot()) {
  return buildInventory(snap, repo, { ...loadRules(), chains })
}

const common = [
  'function|security.d74_check_v1()',
  'function|security.reader_rule_set_v1(uuid,text,jsonb)',
  'table|pipeline.reader_rules',
  'job|d74-runner',
  'setting|pipeline.batch.d74',
  'spec|tests/uat/shared.spec.mjs',
  'guide|src/guide/shared.js'
]
const expected = {
  fees: ['function|security.fee_reader_one_uni_v1()', 'job|uni-fee-reader', ...common].sort(),
  intakes: [...common].sort()
}

function checkChain(plan, rows, reported) {
  assert.ok(plan.roots.length && plan.evidence.trim(), 'missing roots or evidence')
  const byKey = new Map(rows.map(r => [r.key, r]))
  assert.equal(byKey.size, rows.length, 'duplicate census row')
  for (const r of rows) assert.ok(r.key && CLASSES.includes(r.cls), 'invalid census row')
  assert.deepEqual([...reported].sort(), expected[plan.id], plan.id + ' membership')
  for (const key of expected[plan.id]) {
    const r = byKey.get(key)
    assert.ok(r && r.cls !== 'UNPLACED', 'unresolved ' + key)
    if (r.g3) assert.equal(r.cls, 'CONSUMER')
    if (r.eligible) assert.ok(r.cls === 'RETIRE' && !r.holds.length, 'unsafe retirement ' + key)
    if (r.kind === 'job') {
      assert.ok(r.holds.includes(r.job.active ? 'active-job' : 'paused-until-switchover'), key)
      assert.equal(r.eligible, false)
    }
  }
}

// Read the public chain column rather than inferring membership from the fixture graph.
function report(rows) {
  const result = { fees: [], intakes: [] }
  for (const r of toCsvRows(rows)) {
    const ids = Array.isArray(r.chain) ? r.chain : String(r.chain || '').split(/[\s,;|]+/).filter(Boolean)
    for (const id of ids) {
      assert.ok(Object.hasOwn(result, id), 'unknown chain ' + id)
      result[id].push(r.kind + '|' + r.object)
    }
  }
  for (const keys of Object.values(result)) keys.sort()
  return result
}

test('every chain includes shared jobs, settings, specs, guides and transitive dependencies', () => {
  const rows = build([fees, intake])
  const actual = report(rows)
  for (const plan of [fees, intake]) checkChain(plan, rows, actual[plan.id])
})

test('reversing chain declarations preserves both sets and the complete classified census', () => {
  const a = build([fees, intake])
  const b = build([intake, fees])
  const census = rows => rows.map(r => [r.key, r.cls]).sort()
  assert.deepEqual(census(b), census(a))
  assert.deepEqual(report(b), report(a))
  assert.deepEqual(report(b), expected)
})

test('positive control and planted omissions, duplicates and unplaced members', () => {
  const rows = build([fees, intake])
  for (const plan of [fees, intake]) {
    const keys = expected[plan.id]
    checkChain(plan, rows, keys)
    for (const key of keys) {
      assert.throws(() => checkChain(plan, rows, keys.filter(k => k !== key)), /membership/)
      assert.throws(() => checkChain(plan, rows.map(r => r.key === key ? { ...r, cls: 'UNPLACED' } : r), keys), /unresolved/)
    }
    assert.throws(() => checkChain(plan, rows, [...keys, keys[0]]), /membership/)
    assert.throws(() => checkChain(plan, [...rows, rows[0]], keys), /duplicate census/)
  }
})

test('missing root fails even beside a valid root', () => {
  assert.throws(() => build([{ ...fees, roots: [...fees.roots, 'qa_missing_root'] }]), /root|missing|unresolved/i)
})

test('a chain without roots fails', () => {
  assert.throws(() => build([{ ...fees, roots: [] }]), /root|empty|chain/i)
})

test('a bare root cannot silently include two overloads', () => {
  const snap = snapshot()
  const root = snap.functions.find(f => f.n === intake.roots[0])
  assert.ok(root && root.a === '')
  snap.functions.push({ ...root, a: 'uuid' })
  assert.throws(() => build([intake], snap), /ambiguous|overload|root/i)
})
