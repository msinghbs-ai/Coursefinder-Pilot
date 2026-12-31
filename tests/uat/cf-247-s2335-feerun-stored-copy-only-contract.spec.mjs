// Guards: CF-247 s2335 FeeRun-StoredCopyOnly (COORD-S1 release 558 §3; S1-Build-2 LANES 31 Dec 2026 01:34, S1-Build 01:48): a fee list is read only from a stored copy. The changed-page refresh stores the address first and reads that copy with retained_only; the apply reads the same copy, bound to its preview; the by-hand run reads a given or freshly stored copy; the worker refuses by name a read of the address of a list with a core pointer or a stored-copy-only layout (FEE_SCHEDULE_STORED_COPY_REQUIRED).
import fs from 'node:fs'
import { mkdtempSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { buildSync } from 'esbuild'
import { test, expect } from '@playwright/test'

const DIR = 'supabase/functions/fee-schedule-etl/'
const W = fs.readFileSync(DIR + 'index.ts', 'utf8')
const D = fs.readFileSync(DIR + 'ops-dispatch.ts', 'utf8')
const S = fs.readFileSync('scripts/fee-schedule-run.mjs', 'utf8')
const MIG = fs.readFileSync('supabase/migrations/20261217230879_cf247_s2335_feerun_stored_copy_only.sql', 'utf8')
const DBT = fs.readFileSync('supabase/tests/s2335_feerun_stored_copy_only.sql', 'utf8')
async function load(file) {
  const out = join(mkdtempSync(join(tmpdir(), 's2335-')), 'm.mjs')
  buildSync({ entryPoints: [file], bundle: true, format: 'esm', platform: 'neutral', outfile: out, logLevel: 'silent', external: ['npm:*', 'jsr:*'] })
  return import(out)
}

test('the worker asks whether the list has a core pointer at all, and a read error is never "no pointer"', async () => {
  const M = await load(DIR + 'ops-dispatch.ts')
  const calls = []
  const rpc = (answer) => async (fn, args) => { calls.push([fn, args]); return answer }
  expect(await M.corePointerHeld(rpc({ data: { candidate: true, route: 'old', why: 'PROOF_CHANGED' }, error: null }), 'list_a')).toBe(true)
  expect(await M.corePointerHeld(rpc({ data: { candidate: false, route: 'old', why: 'NO_CORE_POINTER' }, error: null }), 'list_a')).toBe(false)
  await expect(M.corePointerHeld(rpc({ data: null, error: { message: 'boom' } }), 'list_a')).rejects.toThrow(/untether read route: boom/)
  expect(calls[0]).toEqual(['svc_untether_read_route_v1', { p_operation: 'fee_schedule_block', p_subject_kind: 'fee_schedule_registration', p_subject_key: 'list_a',
    p_copy_digest: null, p_registration: null, p_rule_set_version: null }])
})

test('a read of the address of a switched list is refused by name before anything is fetched; a stored-copy-only layout is refused, not read as 0 rows', () => {
  expect(W).toMatch(/const VERSION = "fee-schedule-etl-v0\.9\.(4[4-9]|[5-9][0-9])";/)
  const refuse = W.indexOf('detail: "core_pointer"')
  expect(refuse).toBeGreaterThan(0)
  expect(W.slice(W.lastIndexOf('if (!retainedOnly && !registerSource && !overlayMode', refuse), refuse)).toContain('await corePointerHeld(')
  expect(refuse).toBeLessThan(W.indexOf('for (const route of routes)'))  // before any route reads the address
  expect(refuse).toBeLessThan(W.indexOf('const routes: string[] = registerSource || retainedOnly'))
  const split = W.indexOf('detail: "split_block_configured"')
  expect(split).toBeGreaterThan(W.indexOf('const readRules = await scheduleReadRules('))
  expect(split).toBeLessThan(W.indexOf('let dispatch: Dispatch = '))
  expect(W.slice(split - 400, split)).toContain('if (!retainedOnly && !overlayMode && splitBlockConfigured(readRules.splitBlock))')
  expect((W.match(/reason: "FEE_SCHEDULE_STORED_COPY_REQUIRED"/g) || []).length).toBe(2)
  // the stored-copy read itself is unchanged: it asks the dispatcher as before
  expect(W).toContain('if (retainedOnly && capture && !overlayMode && (mode === "dry_run" || mode === "apply" || registerSource) && reg[t(body.schedule)]) {')
  expect(D).toContain('export async function corePointerHeld(rpc: Rpc, schedule: string): Promise<boolean> {')
})

test('the changed-page refresh stores the address first, reads that copy retained_only, and applies the same copy bound to its preview', () => {
  expect(MIG).toMatch(/^-- Replaces: security\.monitor_fee_stage_v1\(pipeline\.monitor_refresh_runs,uuid,text\) \(live md5 ceaed170fb5c5ee349896cfdd87532eb\)/m)
  expect(MIG).toMatch(/^-- Retires: nothing$/m)
  expect(MIG).toContain("is distinct from 'ceaed170fb5c5ee349896cfdd87532eb' then")
  const fn = MIG.slice(MIG.indexOf('create or replace function security.monitor_fee_stage_v1'), MIG.indexOf('do $post$'))
  const cap = fn.indexOf("jsonb_build_object('mode','capture','schedule',reg.schedule_key)")
  const dry = fn.indexOf("jsonb_build_object('mode','dry_run','schedule',reg.schedule_key,'provider_id',provider,\n     'retained_only',true,'storage_path',copy_path,'expected_sha256',sha)")
  const app = fn.indexOf("jsonb_build_object('mode',mode,'schedule',reg.schedule_key,'provider_id',provider,\n     'retained_only',true,'storage_path',copy_path,'expected_sha256',t.preview_sha)")
  expect(cap).toBeGreaterThan(0); expect(dry).toBeGreaterThan(cap); expect(app).toBeGreaterThan(dry)
  // every request the stage makes is a capture or a stored-copy read: no address read remains
  expect((fn.match(/svc_pilot_submit_nonce\('fee-schedule-etl'/g) || []).length).toBe(3)
  expect(fn).not.toContain("'expected_sha256',case when mode='apply'")
  expect(fn).toContain("where e.storage_path=answer->>'storage_path' and e.content_hash=sha")
  expect(fn).toContain("if copy_sha is distinct from t.preview_sha then return jsonb_build_object('status','held','reason','Missing stored fee copy for the accepted preview')")
  expect(fn).toContain('sha is distinct from copy_sha')
  expect(MIG).not.toMatch(/^\s*(drop|delete|truncate|alter table)\b/im)
  expect(MIG).not.toMatch(/https?:\/\//)
  for (const part of ['(A)', '(B)', '(C)', '(D)', '(E)', "raise exception 'CF-DBTEST-PASSED s2335"]) expect(DBT).toContain(part)
})

test('the by-hand run reads a stored copy: the given path with its one SHA-256, or the address stored first; the worker\'s own read only as the fallback', () => {
  const capture = S.indexOf("await post({ mode: 'capture', schedule })")
  const given = S.indexOf('select distinct content_hash as h from pipeline.evidence_artifacts where storage_path = ${lit(storagePath)}')
  expect(given).toBeGreaterThan(0); expect(capture).toBeGreaterThan(given)
  expect(S).toContain("if (rows.length !== 1) { console.error(`::error::storage_path names ${rows.length} stored copies with a SHA-256; exactly one is read`); process.exit(1) }")
  expect(S).toContain('...(stored ? { storage_path: stored.storage_path, retained_only: true, expected_sha256: stored.sha256 } : {}) })')
  expect(capture).toBeLessThan(S.indexOf('let { r, res } = await callWorker(null)'))
  expect(S).toContain("if (mode !== 'register_source' && !stored && fcNeed) {")  // Firecrawl only when no stored copy was read
  expect(S).toContain('stored_copy: stored ? { ...stored, via: storedVia } : null, capture_refused: captureRefused, reason: res.reason,')
})
