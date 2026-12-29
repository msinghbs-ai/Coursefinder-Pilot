// Guards: CF-247 s2173 Engine-EvidenceRefresh fixes (COORD-S1 release 163 §2 and §4, release 164 §1): an apply whose bytes equal a readable open stored copy of the registered address cites that copy and stores none; the fee list parser reads a currency sign printed as its own cell with the amount beside it, and a teach-out row the exclude patterns name stays rejected
import fs from 'node:fs'
import { test, expect } from '@playwright/test'
import { loadBaseline } from '../../cloudflare/reader-burst/test/c1/fee-compare.mjs'

const MIG = fs.readFileSync('supabase/migrations/20261217202000_cf247_s2173_fee_apply_same_copy.sql', 'utf8')
const DBT = fs.readFileSync('supabase/tests/s2173_fee_apply_same_copy.sql', 'utf8')
const IDX = fs.readFileSync('supabase/functions/fee-schedule-etl/index.ts', 'utf8')

// fixture rules (as a university would configure them; none is a live value)
const RULES = { cells: [/^\p{Sc}\s?(\d{1,3}(?:,\d{3})+|\d{4,6})$/u], range: [1000, 200000], exclude: [/teach[- ]?out/i], docAudience: [], otherAudience: [], periodPatterns: {} }

test('a currency sign in its own cell joins the amount beside it; nothing else is joined', async () => {
  const B = await loadBaseline()
  const read = (row) => B.parseRows([row], { ...RULES, cells: [/^[A-Z]{0,3}\s?\p{Sc}\s?(\d{1,3}(?:,\d{3})+|\d{4,6})$/u] }).rows.map((r) => r.amount)
  expect(read('000001A | Master of Example Studies | A$ | 23,104')).toEqual([23104])
  expect(read('000001A | Master of Example Studies | AU $ | 23,104')).toEqual([23104])
  expect(read('000001A | Master of Example Studies | € | 9,500')).toEqual([9500])
  expect(read('000001A | Master of Example Studies | USD | 23,104')).toEqual([])  // letters alone are not a sign
  expect(read('000001A | Master of Example Studies | $ | Not offered')).toEqual([])
  expect(IDX).toContain('const SIGN_CELL = /^[A-Z]{0,3}\\s?\\p{Sc}$/u;')
})

test("today's parser reads both forms and still rejects a teach-out row", async () => {
  const B = await loadBaseline()
  const rows = [
    '000001A | Master of Example Studies | $23,104',
    '000002B | Graduate Certificate in Example | $ | 23,104',
    '000003C | Master of Old Example (teach-out) | $ | 25,000',
    '000004D | Graduate Diploma of Example | $ | Not offered',
  ]
  const p = B.parseRows(rows, RULES)
  expect(p.rows.map((r) => [r.course_cricos, r.amount])).toEqual([['000001A', 23104], ['000002B', 23104]])
  expect(p.rejected).toContain(rows[2])
  expect(p.rejected).toContain(rows[3])
  expect(IDX).toContain('const cells = joinCurrencySign(raw.split(" | ").map((x) => x.trim()).filter(Boolean));')
})

test('the worker asks for the same copy before storing, and stores nothing when one is found', () => {
  const i = IDX.indexOf('await c.rpc("svc_fee_schedule_same_copy_v1"')
  const up = IDX.indexOf('if (!reuse) {  // nothing stored holds these bytes readable')
  expect(i).toBeGreaterThan(-1)
  expect(up).toBeGreaterThan(i)
  expect(IDX).toContain('p_storage_path: reuse || path, p_url: sc.url')
  expect(IDX).toMatch(/const VERSION = "fee-schedule-etl-v0\.9\.(3[1-9]|4[0-9])";/)
})

test('the database: the readable open copy first, the old lookup kept after it; md5 pre-check and read-back', () => {
  expect(MIG).toContain("md5(pg_get_functiondef('public.svc_fee_schedule_apply(text,integer,text,text,text,text,jsonb)'::regprocedure)) <> '4a4e3bdb27114e816fd1b4a9af715db5'")
  expect(MIG).toContain('and e.valid_to is null')
  expect(MIG).toContain('and security.evidence_object_readback_v1(e.id) is null')
  expect(MIG).toContain("p_evidence_id := security.fee_schedule_same_copy_v1(v_provider, coalesce(v_reg.url, p_url), p_sha256);  -- CF-247 s2173")
  expect(MIG).toMatch(/do \$rb\$[\s\S]*s2173 read-back[\s\S]*end \$rb\$;/)
  expect(MIG).toMatch(/^-- Replaces: .+/m)
  expect(MIG).toMatch(/^-- Retires: .+/m)
  expect(MIG).toContain("if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required'")
  for (const k of ['(2) a closed copy', 'no stored object', "raise exception 'CF-DBTEST-PASSED s2173_fee_apply_same_copy"]) expect(DBT).toContain(k.replace('(2) ', ''))
})
