// Guards: release 146 §3 and s2166. Admit now must retain each field's changed-page counts through storage and status.
import { test } from '@playwright/test'
import assert from 'node:assert/strict'
import { readdirSync, readFileSync } from 'node:fs'
import { readStatus } from './support/ondemand-r66.mjs'

// The s2166 fixture has one changed page for both fields. Only the intake job
// has read it. A generic read total cannot substitute for either page count.
export function checkSavedPages(status, providerId) {
  const rows = status.universities.filter(u => u.provider_id === providerId)
  assert.equal(rows.length, 1)
  const [unit] = rows
  for (const [field, read] of [['fees', 0], ['intakes', 1]]) {
    assert.equal(unit[field]?.changed_pages, 1, field + ' changed pages')
    assert.equal(unit[field]?.changed_pages_read, read, field + ' changed pages read')
  }
}

const answer = {
  request: 'synthetic-s2166', request_id: 'synthetic-s2166', kind: 'admit_now',
  state: 'done', settled: true, fields: ['fees', 'intakes'],
  universities: [
    { provider_id: 'legacy', fees: { read: 0 }, intakes: { read: 1 } },
    { provider_id: 'rebound',
      fees: { read: 3, changed_pages: 1, changed_pages_read: 0 },
      intakes: { read: 4, changed_pages: 1, changed_pages_read: 1 } }
  ]
}

test('offline status keeps a measured zero distinct from an unmeasured older cycle', async () => {
  for (const universities of [answer.universities, [...answer.universities].reverse()]) {
    const result = await readStatus({ ...answer, universities })
    checkSavedPages(result, 'rebound')
    const old = result.universities.find(u => u.provider_id === 'legacy')
    for (const field of answer.fields) {
      assert.equal(Object.hasOwn(old[field], 'changed_pages'), false)
      assert.equal(Object.hasOwn(old[field], 'changed_pages_read'), false)
    }
  }
})

test('the persisted result rejects dropped, null, crossed and double-counted values', () => {
  checkSavedPages(answer, 'rebound')
  for (const mutate of [
    u => { for (const f of answer.fields) { delete u[f].changed_pages; delete u[f].changed_pages_read } },
    u => { u.fees.changed_pages_read = null },
    u => { u.fees.changed_pages_read = '0' },
    u => { [u.fees, u.intakes] = [u.intakes, u.fees] },
    u => { u.intakes.changed_pages_read = 2 },
    u => { u.fees.changed_pages = 0 }
  ]) {
    const broken = structuredClone(answer)
    mutate(broken.universities[1])
    assert.throws(() => checkSavedPages(broken, 'rebound'), assert.AssertionError)
  }
})

// The offline handler receives an RPC reply, so it cannot prove that the
// database saved it. Require a rolled-back proof through the real unit chunk
// and public status, beyond the direct helper calls in the original s2166.
test('rolled-back coverage checks both fields after persistence through the public status route', () => {
  const dir = 'supabase/tests'
  const proof = readdirSync(dir).filter(name => /^(s2166|.*admit_now).*\.sql$/.test(name)).some(name => {
    const source = readFileSync(dir + '/' + name, 'utf8')
    if (!source.includes('changed_pages_read')) return false
    const code = source.replace(/\/\*[\s\S]*?\*\/|--[^\n]*/g, '').toLowerCase()
    const chunk = code.search(/\bsecurity\.admit_now_chunk_v1\s*\(/)
    if (chunk < 0) return false
    const saved = code.slice(chunk)
    const call = saved.search(/\bpublic\.admit_now_status_v1\s*\(/)
    if (call < 0) return false
    const status = saved.slice(call)
    const checks = status.split(/\braise\s+exception\s+'cf-dbtest-passed/)[0]
    return /\braise\s+exception\b/.test(checks) &&
      ['fees', 'intakes', 'changed_pages', 'changed_pages_read'].every(key =>
        new RegExp('\\b' + key + '\\b').test(checks))
  })
  assert.ok(proof, 'Extend the rollback fixture through the unit save and public status. Require fees 0/1 and intakes 1/1, including after the next intake chunk.')
})
