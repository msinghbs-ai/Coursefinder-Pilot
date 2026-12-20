// Guards: release 66 item 5, Engine-OnDemandRunAPI, Amendment A, s935 and PC #3976. Bind each lane and actor to the screen gates and exact stored-only scope.
import { test } from '@playwright/test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'

// S1 replays these requests against the isolated handler with fixture credentials.
// These are aliases only. Never persist credentials, auth headers or raw request logs.
const steps = ['read', 'admit', 'validate', 'publish', 'report']
const body = { universities: ['A','B'], steps }
// Normalise fixture identifiers and roles in the test adapter only, never in the product.
const actor = { consumer: 'lane-a', version: 'v1', actor: 'actor-a' }
const post = (credential, payload = body) => ({ credential, method: 'POST', path: '/run', body: payload })
const get = credential => ({ credential, method: 'GET', path: '/run/req-a' })
export const rejected = {
  missingKey: post('absent'), revoked: post('revoked-a'), wrongVersion: post('a-v2-disabled'),
  insufficientRole: post('actor-rank-3'), foreignRead: get('active-b'), revokedRead: get('revoked-a'),
  anonymousRead: get('absent'), absentSteps: post('active-a', { universities: ['A'] }),
  empty: post('active-a', { ...body, steps: [] }), whole: post('active-a', { ...body, steps: null }),
  noUniversity: post('active-a', { ...body, universities: [] }),
  claimActor: post('active-a', { ...body, actor: 'actor-b' }),
  claimLane: post('active-a', { ...body, consumer: 'lane-b' })
}
for (const step of ['uniscout','website_discover','plan','fetch','currency_validator','unknown']) {
  rejected['mixed-' + step] = post('active-a', { ...body, steps: ['read', step] })
}
export const allowed = { start: post('active-a'), status: get('active-a') }

function zeroSpend(x) {
  assert.deepEqual(x.toolsets, [])
  assert.equal(x.paidStages, 0)
  assert.equal(x.pageTextFallbacks, 0)
}
function deny(x) {
  assert.ok([400, 401, 403, 404, 409, 422].includes(x.status))
  assert.equal(x.started, 0)
  assert.equal(x.joined, 0)
  assert.equal(x.exposedResults, 0)
  zeroSpend(x)
}
function accepted(x, request) {
  assert.deepEqual(x.input, request)
  assert.ok(Number.isInteger(x.status) && x.status >= 200 && x.status < 300)
  assert.deepEqual(x.identity, actor)
  assert.equal(x.audit.consumer, actor.consumer)
  assert.equal(x.audit.actor, actor.actor)
  assert.equal(x.audit.method, request.method)
  assert.equal(x.audit.path, request.path)
  zeroSpend(x)
}
function ledger() {
  const x = JSON.parse(readFileSync('tests/fixtures/ondemand-r66/api.json', 'utf8'))
  assert.equal(x.rolledBack, true)
  return x
}

test('one authenticated, logged call per operation with the same gates as the screen', () => {
  const { start, status, screen } = ledger()
  accepted(start, allowed.start)
  accepted(status, allowed.status)
  assert.equal(start.request, 'req-a')
  assert.equal(status.request, start.request)
  const rpc = { name: 'admin_ondemand_run_v1', args: {
    p_scope: { provider_ids: body.universities }, p_steps: steps, p_mode: 'run'
  } }
  assert.deepEqual(start.rpc, rpc)
  assert.deepEqual(screen.rpc, rpc)
  assert.deepEqual(status.rpc, { name: 'admin_ondemand_requests_v1', args: { p_request: start.request } })
  assert.equal(screen.request, start.request)
  assert.deepEqual(status.result, screen.result)
  // Run with the item 3 scope. The API must not agree with an empty or aggregate-only response.
  const fields = JSON.parse(readFileSync('tests/fixtures/ondemand-r66/fields.json', 'utf8'))
  assert.equal(fields.rolledBack, true)
  const reference = fields.status.requests.find(x => x.request === start.request)
  assert.deepEqual(reference.result.universities.map(u => u.provider_id).sort(), body.universities)
  assert.deepEqual(status.result.universities, reference.result.universities)
})

test('invalid credentials, crossed status, role failures and mixed paid steps never reach a run', () => {
  const x = ledger()
  for (const [name, request] of Object.entries(rejected)) {
    const row = x.rejected[name]
    assert.deepEqual(row.input, request, name)
    deny(row)
    if (['missingKey','revoked','wrongVersion','revokedRead','anonymousRead'].includes(name))
      assert.ok([401, 403].includes(row.status), name)
    if (request.credential === 'active-a' || request.credential === 'active-b') {
      assert.equal(row.audit.consumer, request.credential === 'active-a' ? 'lane-a' : 'lane-b')
    }
  }
})

test('single stored steps use the exact screen scope and a second lane retains its own audit identity', () => {
  const { single, secondLane } = ledger()
  for (const step of steps) {
    const x = single[step]
    accepted(x, post('active-a', { universities: ['A'], steps: [step] }))
    assert.deepEqual(x.rpc, { name: 'admin_ondemand_run_v1', args: {
      p_scope: { provider_ids: ['A'] }, p_steps: [step], p_mode: 'run'
    } })
  }
  assert.deepEqual(secondLane.input, post('active-b'))
  assert.deepEqual(secondLane.identity, { consumer: 'lane-b', version: 'v1', actor: 'actor-b' })
  assert.equal(secondLane.audit.consumer, 'lane-b')
  assert.equal(secondLane.audit.actor, 'actor-b')
  assert.ok(secondLane.status >= 200 && secondLane.status < 300)
  assert.ok(secondLane.request && secondLane.request !== 'req-a')
  zeroSpend(secondLane)
})

test('stored-only joins retain steps, ownership and grants even under concurrency', () => {
  const { compatible, broader, concurrent } = ledger().joins
  for (const x of [compatible, concurrent]) {
    assert.deepEqual(x.before, { ...actor, steps, grants: ['stored-only'] })
    assert.deepEqual(x.after, x.before)
    assert.equal(x.openRuns, 1)
    assert.equal(x.started, 0)
    assert.ok(Number.isInteger(x.joined) && x.joined >= 1)
    assert.ok(x.selectedStages.length > 0 && x.selectedStages.every(s => steps.includes(s)))
    assert.equal(x.locksChanged, 0)
    zeroSpend(x)
  }
  assert.ok(concurrent.joined >= 2)
  assert.equal(broader.rank, 4)
  assert.ok(broader.before.steps.includes('fetch'))
  assert.deepEqual(broader.after, broader.before)
  assert.equal(broader.locksChanged, 0)
  deny(broader)
})

test('GitHub request relay preserves the lane, fixed schema and result correlation', () => {
  const relay = ledger().github
  assert.match(relay.source, /^docs\/ondemand\/requests\/lane-a-[^/]+\.json$/)
  assert.match(relay.destination, /^docs\/ondemand\/results\/[^/]+\.json$/)
  assert.deepEqual(relay.payload, body)
  assert.deepEqual(relay.post, allowed.start)
  assert.deepEqual(relay.get, allowed.status)
  assert.equal(relay.result.request, 'req-a')
  assert.deepEqual(relay.result.result, ledger().status.result)
  for (const name of ['extraReason', 'overrideLane', 'paidStep', 'unknownLane']) {
    assert.equal(relay.rejected[name].accepted, false)
    assert.equal(relay.rejected[name].apiCalls, 0)
  }
})

test('a refusal must be genuine, side-effect free and disclose no protected result', () => {
  const refused = { status: 403, started: 0, joined: 0, exposedResults: 0, toolsets: [], paidStages: 0, pageTextFallbacks: 0 }
  deny(refused)
  for (const change of [{status: 200}, {status: 500}, {started: 1}, {joined: 1}, {exposedResults: 1},
    {toolsets: ['firecrawl']}, {paidStages: 1}, {pageTextFallbacks: 1}]) {
    assert.throws(() => deny({ ...refused, ...change }), assert.AssertionError)
  }
})
