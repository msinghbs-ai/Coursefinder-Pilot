// Guards: D74 fixes, Platform Admin approval 11 Dec 2026 07:10 (APPROVED BY NAME, RULE 0.1: fee-year dedupe, full-stop band score, D74 English proof judges on-demand reads, automatic rebind on requalification)
// CF-247 s1895. supabase/migrations/20261215010000_cf247_d74_fixes_11dec.sql, supabase/functions/coverage-sweep/d74-proof.ts
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import { pathToFileURL } from 'node:url'

const MIG = 'supabase/migrations/20261215010000_cf247_d74_fixes_11dec.sql'
const sql = () => fs.readFileSync(MIG, 'utf8')
const proof = () => import(pathToFileURL('supabase/functions/coverage-sweep/d74-proof.ts').href)

test('every replaced function is md5-guarded and edited in place, with the approval quoted', () => {
  const s = sql()
  for (const [sig, md5] of [
    ['security.course_fee_dedupe_v1(boolean,uuid[])', '613165a85769a2406bc6997aadf28d41'],
    ['security.d74_fee_batch_v1(uuid,uuid,integer,integer)', '54a8bc9a371c677c1d58b8ddd8ac0768'],
    ['security.ielts_named_block_v2(text,jsonb)', '90a6677217c81b86f9a96495f03f948a'],
    ['security.english_test_named_block_v1(text,text)', 'b427db35a915fad11869550052a00271'],
    ['security.d74_english_batch_v1(uuid,uuid,integer,integer)', '7f6a99c54b5a19536488b7922c5b8dfd'],
    ['security.d74_english_test_batch_v1(uuid,uuid,integer,integer)', '22c3c3d13b55bdc02dcb98b31792a354'],
    ['security.mdg_cycle_module_plan_v1(uuid,text)', 'ae6b77befc9f17dd2d9f90ab1fa5e4c9'],
  ]) expect(s).toContain(`('${sig}', '${md5}')`)
  expect(s).toContain('APPROVED BY NAME, in writing, by the Platform Admin on 11 Dec 2026 at 07:10-07:20 AEDT')
  expect(s).toContain('is not found exactly % time(s)')
  expect(s).toMatch(/^-- Replaces: /m)
  expect(s).toMatch(/^-- Retires: /m)
  expect(s).not.toMatch(/\b(delete\s+from|drop\s+(table|column|function)|truncate)\b/i)
  expect(s).not.toMatch(/https?:\/\//)                       // RULE 0.5: no catalogue value
  expect(s).not.toMatch(/cron\.|manual_locks\s+set|website_v2_|zoho_edge_/) // no cron, lock or consumer object
})

test('item 1: the tuition dedupe compares within one fee year, and the fee disposition keeps the writer reason', () => {
  const s = sql()
  expect(s).toContain('$a$partition by f.course_id, f.audience, f.fee_type, f.fee_year, f.amount$a$, 3);')
  expect(s).toContain('$a$partition by course_id, audience, fee_type, fee_year, amount order by rk desc$a$, 1);')
  expect(s).toContain('alter table pipeline.d74_row_dispositions add column if not exists writer_reason text;')
  expect(s).toContain("proof_ok,proposed_value,writer_reason)")
  expect(s).toContain("concat_ws(':',writer_row->>'outcome',writer_row->>'reason')")
})

test('item 2: a band score that ends a sentence is read, in SQL and in the container mirror alike', async () => {
  const s = sql()
  expect(s).toContain(String.raw`$a$b constant text := '([4-9](?:[.][05])?)(?!\.?[0-9])';$a$`)
  expect(s).toContain(String.raw`$a$n constant text := '([0-9]{1,3}(?:[.][05])?)(?!\.?[0-9])';$a$`)
  const { ieltsNamedBlock } = await proof()
  const snap = { ielts_block: { groups: [] } }
  const r = ieltsNamedBlock('IELTS overall band score of 6.5 with no band less than 6.0. Applicants must apply', snap)
  expect(r?.complete).toBe(true)
  expect(r?.overall).toBe(6.5)
  expect(r?.lowest).toBe(6)
  // a score with a further digit is not a band score
  expect(ieltsNamedBlock('IELTS overall band score of 6.5 with no band less than 6.25', snap)?.complete).not.toBe(true)
  // S2-DEV-B's whole-word fix, now in the mirror too: "overall band score" is not a rule for every band
  expect(ieltsNamedBlock('IELTS (Academic) overall band score of 6.5', snap)?.complete).not.toBe(true)
  expect(ieltsNamedBlock('IELTS overall band score of 6.5 with all bands at least 6.0', snap)?.lowest).toBe(6)
  const ts = fs.readFileSync('supabase/functions/coverage-sweep/d74-proof.ts', 'utf8')
  expect(ts).toContain('const B = "([4-9](?:[.][05])?)(?!\\\\.?[0-9])"')
  expect(ts).toContain('|\\\\m(?:each|all)\\\\s+(?:bands?')
})

test('item 3: the English writers accept the proved capture of the course\'s bound page', () => {
  const s = sql()
  expect(s).toContain("on e.id=item.evidence_id and e.content_hash=item.sha256 and e.source_url=p.url where p.course_id=item.course_id")
  expect(s).toContain("join pipeline.evidence_artifacts e on e.id = item.evidence_id and e.content_hash = item.sha256 and e.source_url = p.url")
  expect(s).toMatch(/d74fix_edit\('security\.d74_english_batch_v1[\s\S]*?, 2\);/)
})

test('item 4: a passing module requalification on the confirmed build binds the active version\'s module', () => {
  const s = sql()
  expect(s).toContain('from pipeline.mapping_module_qualifications mq')
  expect(s).toContain("mq.reader_build = p_build and mq.saved_at >= c")
  expect(s).toContain("coalesce((mq.result->>'passed')::boolean, false)")
  expect(s).toContain("'bound_via', 'module_requalification'")
  expect(s).not.toMatch(/update\s+pipeline\.uni_adapter_mapping_versions/i)  // no hand copy, no rewrite of the version record
})
