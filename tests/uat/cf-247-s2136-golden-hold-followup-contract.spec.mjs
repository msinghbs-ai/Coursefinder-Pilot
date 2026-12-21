// Guards: S3-Build QA HOLDs on merged #2467 at 5599ea0f (21 Dec 2026 23:17:50; COORD-S1 queue 23:48, Engine-ReaderGateMaintenance): while a
// fees golden specimen is held, the previous-year roll-over passes only with notes unchanged or exactly the roll-over's own note; the s2129
// roll-over proof cannot skip; the lane route ondemand-run accepts golden_recheck and forwards only universities and module (mocked HTTP).
import fs from 'node:fs'
import { createHash } from 'node:crypto'
import { stripTypeScriptTypes } from 'node:module'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217198600_cf247_s2136_golden_hold_rollover_notes.sql', 'utf8')
const code = MIG.replace(/^\s*--.*$/gm, '')
const DBT = fs.readFileSync('supabase/tests/s2129_golden_hold_first_fill.sql', 'utf8')
const FN_PATH = 'supabase/functions/ondemand-run/index.ts'

// load the real route with a mocked runtime and a mocked database client; every rpc call is recorded
function loadRoute({ goodToken }) {
  const calls = []
  let handler = null
  const src = fs.readFileSync(FN_PATH, 'utf8').replace(/^import .*$/gm, '')
  const js = stripTypeScriptTypes(src)
  const Deno = { env: { get: (k) => ({ SUPABASE_URL: 'http://mock.invalid', SUPABASE_SERVICE_ROLE_KEY: 'mock-service' })[k] }, serve: (h) => { handler = h } }
  const goodHash = createHash('sha256').update(goodToken).digest('hex')
  const createClient = () => ({
    rpc: async (name, args) => {
      calls.push({ name, args })
      if (name === 'api_key_auth_v1') return args.p_token_sha256 === goodHash ? { data: { key_name: 'lane_test' }, error: null } : { data: null, error: null }
      if (name === 'ondemand_api_v1') return { data: { action: args.p_action, universities: [] }, error: null }
      return { data: null, error: null }
    },
  })
  new Function('Deno', 'createClient', js)(Deno, createClient)
  return { calls, call: (init) => handler(new Request('http://mock.invalid/ondemand-run', { method: 'POST', ...init })) }
}

test('the fence: a held roll-over keeps notes or writes exactly the roll-over note (edited against the definition read)', () => {
  expect(code).toContain("'security.mdg_write_fence_trg_v1()'::regprocedure, '732a980f2a4ef6ce51565726b41b1ae5'")
  expect(code).toContain('and (new.notes is not distinct from old.notes')
  expect(code).toContain("or new.notes = coalesce(old.notes || ' | ', '') || 'superseded by the ' || security.d74_reporting_year_v1()")
  expect(code).toContain("|| ' fee of the same course, type and audience (s1764) ' || to_char(now() at time zone 'Australia/Melbourne', 'YYYY-MM-DD'))")
})

test('the rolled-back s2129 test cannot skip the roll-over proof and carries the notes-rewrite case', () => {
  expect(DBT).not.toContain("raise notice 's2129: the % row is not kept active by the fee-year gate; the roll-over check is skipped'")
  expect(DBT).not.toContain('prev := null')
  expect(DBT).toContain("raise exception 's2129-setup: the % row is not kept active by the fee-year gate; the roll-over proof cannot run', p_year; end if;")
  expect(DBT).toContain('perform pg_temp.s2129_prev_active(prev, cur);')
  // the guard is proved: a planted inactive predecessor must fail setup
  expect(DBT).toContain("'(setup guard) an inactive predecessor did not fail setup: %'")
  for (const k of ["'(2b) a roll-over that rewrites notes passed a held specimen: %'", "'(2b) the roll-over''s own note was refused on a held specimen: %'",
    "'(2) the previous-year row was not rolled over: %'", 'CF-DBTEST-PASSED s2129'])
    expect(DBT).toContain(k)
})

test('ondemand-run: an authenticated golden_recheck forwards only universities and a non-default module to the server function', async () => {
  const r = loadRoute({ goodToken: 'good-lane-key' })
  const res = await r.call({ headers: { authorization: 'Bearer good-lane-key', 'content-type': 'application/json' },
    body: JSON.stringify({ action: 'golden_recheck', universities: ['p-1'], module: 'intakes', steps: ['read'], courses: ['c-1'], extra: true }) })
  expect(res.status).toBe(200)
  const sent = r.calls.filter((c) => c.name === 'ondemand_api_v1')
  expect(sent).toHaveLength(1)
  expect(sent[0].args).toEqual({ p_key_name: 'lane_test', p_action: 'golden_recheck', p_body: { universities: ['p-1'], module: 'intakes' } })
  expect((await res.json()).action).toBe('golden_recheck')
  // x-api-key signs in the same way
  const r2 = loadRoute({ goodToken: 'good-lane-key' })
  const res2 = await r2.call({ headers: { 'x-api-key': 'good-lane-key' }, body: JSON.stringify({ action: 'golden_recheck', universities: ['p-2'] }) })
  expect(res2.status).toBe(200)
  expect(r2.calls.find((c) => c.name === 'ondemand_api_v1').args.p_body).toEqual({ universities: ['p-2'] })
})

test('ondemand-run: an unauthorised golden_recheck is refused before the server function', async () => {
  for (const headers of [{ authorization: 'Bearer wrong-key' }, {}]) {
    const r = loadRoute({ goodToken: 'good-lane-key' })
    const res = await r.call({ headers, body: JSON.stringify({ action: 'golden_recheck', universities: ['p-1'], module: 'fees' }) })
    expect(res.status).toBe(401)
    expect((await res.json()).error.code).toBe('AUTHENTICATION_REQUIRED')
    expect(r.calls.some((c) => c.name === 'ondemand_api_v1')).toBe(false)
  }
  // an action the route does not know is still refused
  const r = loadRoute({ goodToken: 'good-lane-key' })
  const res = await r.call({ headers: { authorization: 'Bearer good-lane-key' }, body: JSON.stringify({ action: 'golden_recheck_all', universities: ['p-1'] }) })
  expect(res.status).toBe(400)
  expect(r.calls.some((c) => c.name === 'ondemand_api_v1')).toBe(false)
})

test('no catalogue value, no drop or delete, no consumer API change, Decision 260 lines', () => {
  expect(code).not.toMatch(/drop |delete from|alter |https?:\/\/|[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/i)
  expect(code).not.toMatch(/create or replace function public\.|website_v2|zoho_edge|website_edge|website_api_v2/i)
  expect(MIG).toMatch(/^-- Replaces: .+$/m)
  expect(MIG).toMatch(/^-- Retires: nothing$/m)
})
