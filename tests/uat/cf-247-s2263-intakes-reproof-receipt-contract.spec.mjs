// Guards: CF-247 s2263 Intakes-ReproofReceiptOnUnchanged (COORD-S1 releases 431 §7 and 432 §3): an unchanged dated start leaves one re-proof receipt naming its row, the read's stored copy with its hash and the date; the value never changes; no second receipt for the same copy and date; none under a manual lock.
// Source contract on the migration (no database). Rolled-back database proofs, one per university: supabase/tests/s2263_intakes_reproof_receipt_part_1.sql to part_5.sql.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import crypto from 'node:crypto'

const sql = fs.readFileSync('supabase/migrations/20261217229862_cf247_s2263_intakes_reproof_receipt.sql', 'utf8')
const before = fs.readFileSync('supabase/migrations/20261217229833_cf247_s2240_intake_gate_identity_step2.sql', 'utf8')
const bodyOf = (t) => t.match(/CREATE OR REPLACE FUNCTION security\.reader_job_admit_intakes_v1\([\s\S]*?AS \$function\$([\s\S]*?)\$function\$/)[1]
const fn = bodyOf(sql), old = bodyOf(before)
const code = sql.replace(/^\s*--.*$/gm, '')
const md5 = (s) => crypto.createHash('md5').update(s).digest('hex')
const branch = fn.slice(fn.indexOf('-- CF-247 s2263 (releases 431'), fn.indexOf("'reproof_refused', left(sqlerrm, 200)"))

test('housekeeping: one function replaced on the body s2240 leaves; nothing dropped, deleted or temporary; no schedule or setting; no catalogue value; G3 untouched', () => {
  expect(sql).toMatch(/^-- Replaces: the unchanged branch for a dated start inside security\.reader_job_admit_intakes_v1$/m)
  expect(sql).toMatch(/^-- Retires: nothing$/m)
  expect(code.match(/create or replace function/gi)).toHaveLength(1)
  expect(code.slice(code.indexOf('$pre$'), code.lastIndexOf('$pre$'))).toContain(md5(old))
  expect(code.slice(code.indexOf('$post$'))).toContain(md5(fn))
  expect(code).not.toMatch(/create\s+(temp|table|index|view|trigger)|alter\s+table|\bdelete\s+from\b|\bdrop\s+|\btruncate\b/i)
  expect(code).not.toMatch(/website_v2_|website_edge_|website_api_v2_|zoho_edge_|svc_website_settings_v1|\bapi\./)
  expect(code).not.toMatch(/cron\.(schedule|unschedule|alter_job)|platform_toolset_settings|https?:|\b\d{6}[A-Z]\b|\b[0-9a-f]{8}-[0-9a-f]{4}-/)
})

test('only lines are added: every line of the earlier body is still there, in its order', () => {
  const now = fn.split('\n'); let at = 0
  for (const line of old.split('\n')) { const i = now.indexOf(line, at); expect(i, line).toBeGreaterThanOrEqual(0); at = i + 1 }
})

test('the receipt sits in the dated unchanged branch only, after every check, and names the row, the copy, its hash, the build and the date', () => {
  expect(fn.indexOf('-- CF-247 s2263 (releases 431')).toBeGreaterThan(fn.indexOf("'rule_b_month_differs'"))
  expect(fn.match(/'intake_reproof'/g)).toHaveLength(1)
  for (const s of ["'contract', 'pilot_write_v1'", "'write', 'reproof'", "'row_id', v_id", "'reader_build', r.read_build", "'after', jsonb_build_object('start_date', rp.start_date",
    "'evidence', jsonb_build_object('id', r.evidence_id, 'sha256', rp.content_hash", "'before', jsonb_build_object('start_date', rp.start_date, 'evidence_id', rp.own_ev, 'receipt', v_rcpt)", "'reversible', true"]) expect(branch).toContain(s)
})

test('no receipt for the same copy and date, a lock, two live rows of the start, or a copy that is not the one read, not own-host or older; only the evidence is ever updated', () => {
  expect(branch).toContain('rp.n_rows = 1 and coalesce(rp.fresh, false) and rp.storage_path is not null and rp.content_hash is not null and rp.content_hash = r.read_sha')
  expect(branch).toContain("security.provider_page_host_v1(r.provider_id, rp.source_url) = 'own'")
  expect(branch).toContain("m.field in ('intakes', 'all')")
  expect(branch).toContain('if not coalesce(v_same, false) or rp.own_ev is distinct from r.evidence_id then')
  expect(branch.match(/update catalogue\.course_intakes set [^;]*/g)).toEqual(["update catalogue.course_intakes set evidence_id = r.evidence_id where id = v_id and status = 'active' returning id into v_own"])
})

test('five rolled-back proofs, one per university of the release, each with the second pass; the seven named starts are left out by name', () => {
  for (const n of [1, 2, 3, 4, 5]) {
    const t = fs.readFileSync(`supabase/tests/s2263_intakes_reproof_receipt_part_${n}.sql`, 'utf8')
    expect(t).toContain(`raise exception 'CF-DBTEST-PASSED s2263 university ${n}:`)
    expect(t).toContain('the same reads left % more receipts')
    expect(t).not.toMatch(/^\s*(begin|commit|rollback)\s*;/im)
  }
  expect(fs.readFileSync('supabase/tests/s2263_intakes_reproof_receipt_part_1.sql', 'utf8')).toContain('of the seven named starts have a re-proof receipt')
})
