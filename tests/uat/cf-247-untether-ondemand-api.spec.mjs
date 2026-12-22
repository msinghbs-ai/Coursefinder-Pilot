// Guards: release 66 item 5, release 69 §§5,8, release 72 and Amendment C. s2080 POST actions, scoped lane and stored-only gates.
import { test } from '@playwright/test'
import assert from 'node:assert/strict'
import { invoke, readStatus } from './support/ondemand-r66.mjs'

// Synthetic RPC replies exercise the deployed handler contract. S1's rolled-back s2080 proof owns actor,
// stage and grant enforcement. This test must fail on request widening, lost refusals or status substitution.
const universities = ['A', 'B']
const steps = ['read', 'admit', 'validate', 'publish', 'report']
const accepted = { request: 'req-a', starting: universities, runs: [], refused: [] }

test('explicit stored-only choices, missing steps and preview reach the common gate without a reason', async () => {
  for (const action of ['run', 'preview']) {
    for (const selection of [undefined, steps, ...steps.map(k => [k])]) {
      const input = selection === undefined ? { universities } : { universities, steps: selection }
      const data = action === 'run' ? accepted : { can_run: true, universities }
      const { status, json, actions } = await invoke({ action, ...input }, { data })
      assert.equal(status, 200)
      assert.deepEqual(actions[0].p_body, input)
      if (action === 'preview') assert.equal(json.can_run, true)
      else {
        assert.equal(json.request, 'req-a')
        assert.deepEqual(json.starting, universities)
        assert.deepEqual(json.runs, [])
        assert.deepEqual(json.refused, [])
      }
    }
  }
})

test('missing or rejected identity reaches neither start nor status', async () => {
  for (const body of [{ action: 'run', universities, steps }, { action: 'status', request: 'req-a' }]) {
    for (const opt of [{ anonymous: true }, { invalid: true }]) {
      const r = await invoke(body, { data: accepted }, opt)
      assert.equal(r.status, 401)
      assert.equal(r.json.error.code, 'AUTHENTICATION_REQUIRED')
      assert.equal(r.json.request, undefined)
      assert.equal(r.json.universities, undefined)
    }
  }
})

test('lane identity comes from authentication, including a second lane and a foreign status miss', async () => {
  const lane = 'lane_b'
  const r = await invoke({ action: 'run', universities, consumer: 'lane_a', actor: 'other', reason: 'extra' },
    { data: { request: 'req-b' } }, { lane })
  assert.equal(r.status, 200)
  assert.equal(r.json.request, 'req-b')
  assert.deepEqual(r.actions[0].p_body, { universities })
  const miss = await invoke({ action: 'status', request: 'req-a' }, { data: { found: false } }, { lane })
  assert.equal(miss.status, 200)
  assert.equal(miss.json.found, false)
  for (const k of ['universities','runs','result','receipts']) assert.equal(miss.json[k], undefined)
})

test('explicit invalid choices cannot become defaults and a stored-only refusal reaches the caller', async () => {
  const invalid = [[], null, 'read', ...['fetch','uniscout','website_discover','plan','currency_validator','unknown'].map(k => ['read', k])]
  for (const choice of invalid) {
    const r = await invoke({ action: 'run', universities, steps: choice },
      { error: { message: 'INVALID_INPUT: stored steps required' } })
    assert.deepEqual(r.actions[0].p_body, { universities, steps: choice })
    assert.equal(r.status, 400)
    assert.equal(r.json.error.code, 'INVALID_INPUT')
    assert.equal(r.json.request, undefined)
  }
})

test('permission denial and a temporary backend fault do not expose a successful request or database detail', async () => {
  for (const [code, expected] of [['42501', 403], ['57014', 503]]) {
    const r = await invoke({ action: 'run', universities, steps }, { error: { code, message: 'internal-sentinel' } })
    assert.equal(r.status, expected)
    assert.equal(r.json.request, undefined)
    assert.doesNotMatch(JSON.stringify(r.json), /internal-sentinel/)
  }
})

test('a pending start, exact join and incompatible run remain distinguishable in status', async () => {
  const runs = [{ run_id: 'run-a', provider_id: 'A', joined: true, state: 'done' }]
  const refused = [{ provider_id: 'B', refused: 'INCOMPATIBLE_OPEN_RUN' }]
  const pending = await readStatus({ ...accepted, state: 'running', settled: false })
  assert.equal(pending.settled, false)
  assert.deepEqual(pending.starting, universities)
  const closed = await readStatus({ request: 'req-a', state: 'closed', settled: true, runs, refused })
  assert.equal(closed.settled, true)
  assert.deepEqual(closed.runs, runs)
  assert.deepEqual(closed.refused, refused)
})

// Assertions for S1's independent observations. Mutation cases check the verifier, not the live join or relay.
export function checkJoin(x) {
  assert.equal(x.openRuns, 1)
  assert.equal(x.started, 0)
  assert.ok(Number.isInteger(x.joined) && x.joined >= 2)
  assert.ok(x.before.owner && x.before.actor && x.before.lane)
  assert.deepEqual(x.before.grants, ['stored-only'])
  assert.deepEqual(x.before.steps, steps)
  assert.deepEqual(x.after, x.before)
  assert.ok(x.selectedStages.length > 0 && x.selectedStages.every(s => steps.includes(s)))
  assert.equal(x.locksChanged, 0)
  assert.deepEqual(x.toolsets, [])
  assert.equal(x.paidStages, 0)
  assert.equal(x.pageTextFallbacks, 0)
}

test('the concurrent join verifier rejects a lost owner, changed scope, elevated grant or second run', () => {
  const before = { lane: 'lane_a', actor: 'actor-a', owner: 'req-a', steps, grants: ['stored-only'] }
  const valid = { openRuns: 1, started: 0, joined: 2, before, after: structuredClone(before),
    selectedStages: ['read'], locksChanged: 0, toolsets: [], paidStages: 0, pageTextFallbacks: 0 }
  checkJoin(valid)
  for (const change of [
    x => { x.after.owner = 'req-b' }, x => { x.after.steps.pop() },
    x => { x.after.grants.push('fetch') }, x => { x.openRuns++ },
    x => { x.selectedStages.push('fetch') }, x => { x.locksChanged++ }
  ]) {
    const copy = structuredClone(valid)
    change(copy)
    assert.throws(() => checkJoin(copy), assert.AssertionError)
  }
})

export function checkRelay(x) {
  assert.match(x.source, /^docs\/ondemand\/requests\/lane_a-\d{8}T\d{4,6}\.json$/)
  assert.equal(x.destination, x.source.replace('/requests/', '/results/'))
  assert.deepEqual(x.payload, { universities, steps })
  assert.deepEqual(x.post, { action: 'run', ...x.payload })
  assert.equal(x.submitCount, 1)
  assert.equal(x.initial.state, 'running')
  assert.ok(x.initial.request)
  assert.deepEqual(x.poll, { action: 'status', request: x.initial.request })
  assert.equal(x.status.request, x.initial.request)
  assert.equal(x.status.settled, true)
  assert.equal(x.result.request, x.status.request)
  assert.equal(x.result.state, 'closed')
  assert.equal(x.result.request_state, x.status.state)
  assert.deepEqual(x.result.universities, x.status.universities)
}

test('release 73 relay verifier rejects replay, reason injection, premature closure and crossed results', () => {
  const input = { universities, steps }
  const request = 'req-a'
  const rows = [{ provider_id: 'A' }, { provider_id: 'B' }]
  const sample = { source: 'docs/ondemand/requests/lane_a-20261220T1410.json',
    destination: 'docs/ondemand/results/lane_a-20261220T1410.json', submitCount: 1,
    payload: input, post: { action: 'run', ...input }, initial: { request, state: 'running' },
    poll: { action: 'status', request }, status: { request, state: 'closed', settled: true, universities: rows },
    result: { request, state: 'closed', request_state: 'closed', universities: structuredClone(rows) } }
  checkRelay(sample)
  for (const change of [
    x => { x.submitCount++ }, x => { x.payload.reason = 'extra' }, x => { x.status.settled = false },
    x => { x.status.request = 'req-b' }, x => { x.result.universities.pop() }
  ]) {
    const copy = structuredClone(sample)
    change(copy)
    assert.throws(() => checkRelay(copy), assert.AssertionError)
  }
})
