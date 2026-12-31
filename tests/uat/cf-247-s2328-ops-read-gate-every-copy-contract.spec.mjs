// Guards: CF-247 s2328 OpsRead-GateEveryCopy (COORD-S1 release 531 sections 1 and 2): every copy ops_read reads is asked the reader gate's own test of public stored university evidence; a copy that fails is refused by name and never read; an answer already stored on such a copy is never taken for a new entry clause; the gate is not widened.
// Source contract on the migration and the edge function (no database). The rolled-back database proof is supabase/tests/s2328_ops_read_gate_every_copy.sql.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import { pathToFileURL } from 'node:url'

const dir = 'supabase/migrations/'
const sql = fs.readFileSync(dir + fs.readdirSync(dir).find((f) => f.includes('_s2328_')), 'utf8'), code = sql.replace(/^\s*--.*$/gm, '').replace(/\s--\s.*$/gm, '')
const t = fs.readFileSync('supabase/tests/s2328_ops_read_gate_every_copy.sql', 'utf8')
const src = fs.readFileSync('supabase/functions/ondemand-reader-callback/ops-read.ts', 'utf8')
const { opsRead } = await import(pathToFileURL('supabase/functions/ondemand-reader-callback/ops-read.ts').href)

test('exact replacements on the live definitions; nothing dropped, scheduled or set; the gate is not widened', () => {
  for (const m of ['de50fe47f5ba0d440eb25c811cbf3a7a', 'bd96eed03ceed5d1ade1aefff4d06134']) expect(sql).toContain(m)
  expect(sql.match(/is not found exactly once'/g)).toHaveLength(1)
  expect(code).not.toMatch(/\bdrop\s+(function|table|view|trigger)\b|\bdelete\s+from\b|\btruncate\b|create\s+temp|cron\.(schedule|unschedule)|platform_toolset_settings|reader_rules/i)
  expect([...new Set([...code.matchAll(/\b(?:insert\s+into|update)\s+((?:pipeline|catalogue|ref|search|api)\.\w+)/gi)].map((m) => m[1]))]).toEqual(['pipeline.component_register'])
  expect(sql).toMatch(/^-- Replaces: /m); expect(sql).toMatch(/^-- Retires: nothing$/m)
  // the gate's own lines are not a place of any replacement
  expect(code).not.toMatch(/\$a\$[^$]*(HELD:NOT_PUBLIC_STORED_EVIDENCE|p_action = 'gate')/)
})

test('the test is the gate\'s own conditions, written once, and a copy that is not stored fails it', () => {
  const fn = code.match(/create function security\.reader_evidence_public_v1\(p_evidence uuid\)[\s\S]*?\$function\$([\s\S]*?)\$function\$/)[1]
  for (const c of ["e.storage_path is not null", "e.evidence_type = 'source_snapshot'", "coalesce(e.source_url, '') ~ '^https://'", "e.storage_path ~ '^layer2/'", "coalesce(e.content_hash, '') ~ '^[0-9a-f]{64}$'"]) expect(fn).toContain(c)
  expect(fn).toMatch(/where e\.id = p_evidence\), false\)/)
  expect(code).toContain('revoke all on function security.reader_evidence_public_v1(uuid) from public, anon, authenticated')
})

test('evidence_check is read only: no slot, no run row, a bounded list of ids, every refusal named', () => {
  const action = code.match(/elsif p_action = 'evidence_check' then([\s\S]*?)elsif p_action = 'record' then/)[1]
  expect(action).not.toMatch(/insert|update|reader_slot_choose_v1|cloudflare_reader_runs|pipeline_num_v1/)
  expect(action).toContain("security.reader_evidence_public_v1(x.id::uuid)")
  expect(action).toContain("'NOT_PUBLIC_STORED_EVIDENCE'")
  expect(sql).toContain("> 500 then raise exception 'INVALID_INPUT: at most 500 evidence ids in one call'; end if;  -- fixed:")
  expect(sql).toContain("'INVALID_INPUT: action is gate, evidence_check, record, credit, reset, status or list'")
})

test('an entry clause copy that fails the test proves nothing, before any stored answer is looked at', () => {
  expect(sql).toContain("then 'RETAINED_HASH_MISMATCH'\n    when not security.reader_evidence_public_v1(v_ev) then 'NOT_PUBLIC_STORED_EVIDENCE'")
  // the reason case runs before the stored answer lookup in the live definition, so the answer on such a copy is never taken
  expect(sql).toContain("security.entry_clause_copy_outcome_v1(uuid,uuid,jsonb,text,jsonb)', $a$then 'RETAINED_HASH_MISMATCH'")
})

const id = (n) => `00000000-0000-4000-8000-${String(n).padStart(12, '0')}`
const due = (n) => ({ evidence_id: id(n), text: 'page ' + n, field: 'aer', op_version: 1, keys: {}, input: {}, ref: { key: 'k' + n, copy: 'not the digest', registration: 'r', rules: 'r' } })
async function run(requests, check) {
  const calls = [], sent = []
  const rpc = async (fn, a) => {
    calls.push([fn, a])
    if (fn === 'svc_untether_op_requests_v1') return { data: { build: 'b', due: requests.length, requests }, error: null }
    if (a.p_action === 'evidence_check') return check(a.p_args.evidence_ids)
    return { data: { ok: true, slot: 'reader-01', run_id: 'run' }, error: null }
  }
  const fetcher = async (_u, i) => { sent.push(JSON.parse(i.body)); return { status: 200, json: async () => ({}) } }
  const r = await opsRead({ rpc, fetcher, env: (k) => (k === 'READER_BURST_URL' ? 'https://gateway.invalid' : 'k'.repeat(40)), body: { action: 'ops_read', operation: 'entry_clause', provider_id: id(9), limit: 5 } })
  return { ...r, calls, sent, gate: calls.filter((c) => c[1]?.p_action === 'gate'), checks: calls.filter((c) => c[1]?.p_action === 'evidence_check') }
}

test('ops_read asks every copy first; a copy that fails is refused by name and never read; the gate run opens on a copy that passed', async () => {
  const r = await run([due(1), due(2), due(3), due(2)], (ids) => ({ data: { ok: true, passed: ids.filter((x) => x !== id(1)), refused: { [id(1)]: 'NOT_PUBLIC_STORED_EVIDENCE' } }, error: null }))
  expect(r.checks).toHaveLength(1); expect(r.checks[0][1].p_args.evidence_ids).toEqual([id(1), id(2), id(3)])
  expect(r.calls.findIndex((c) => c[1]?.p_action === 'evidence_check')).toBeLessThan(r.calls.findIndex((c) => c[1]?.p_action === 'gate'))
  expect(r.gate).toHaveLength(1); expect(r.gate[0][1].p_args.evidence_id).toBe(id(2))
  expect(r.body.refused.NOT_PUBLIC_STORED_EVIDENCE).toBe(1)
  // the copies that passed go on to the existing checks (here: the digest), the failing one is never read
  expect(r.body.refused.TEXT_DIGEST_DIFFERS).toBe(3); expect(r.sent).toHaveLength(0)
  expect(r.calls.filter((c) => c[0] === 'svc_untether_op_answer_store_v1')).toHaveLength(0)
})

test('with every copy refused no gate run is opened; a check that cannot be read stops the call before anything is read', async () => {
  const none = await run([due(1), due(2)], (ids) => ({ data: { ok: true, passed: [], refused: Object.fromEntries(ids.map((x) => [x, 'NOT_PUBLIC_STORED_EVIDENCE'])) }, error: null }))
  expect(none.status).toBe(200); expect(none.body).toMatchObject({ ok: true, asked: 0, stored: 0, refused: { NOT_PUBLIC_STORED_EVIDENCE: 2 } }); expect(none.gate).toHaveLength(0)
  for (const bad of [{ data: null, error: { message: 'x' } }, { data: { ok: false }, error: null }, { data: { ok: true }, error: null }]) {
    const r = await run([due(1)], () => bad)
    expect(r).toMatchObject({ status: 409, body: { ok: false, error: 'EVIDENCE_NOT_CHECKED' } }); expect(r.gate).toHaveLength(0); expect(r.sent).toHaveLength(0)
  }
  expect(src).toContain('refuse("NOT_PUBLIC_STORED_EVIDENCE")')
  expect(fs.readFileSync('supabase/functions/ondemand-reader-callback/index.ts', 'utf8')).toContain('const VERSION = "ondemand-reader-callback-v1.5.12"')
})

test('the database proof covers every part', () => { for (const k of ['(A)', '(B)', '(C)', '(D)', '(E)', 'CF-DBTEST-PASSED s2328']) expect(t).toContain(k) })
