// Guards: D74 retry after hold clears, Platform Admin approval 11 Dec 2026 09:16 (APPROVED BY NAME, RULE 0.1: D74 judges again a proved row refused at the write once the hold, lock, fence or binding that refused it changes, for every field; consolidated with no re-proof of held values, Platform Admin approval 11 Dec 2026 08:04, and the inputs-key settings churn fix)
// CF-247 s1896. supabase/migrations/20261215030000_cf247_d74_retry_after_hold_clears.sql
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const MIG = 'supabase/migrations/20261215030000_cf247_d74_retry_after_hold_clears.sql'
const sql = () => fs.readFileSync(MIG, 'utf8')

test('every replaced function is md5-guarded and edited in place, with the approvals quoted', () => {
  const s = sql()
  for (const [sig, md5] of [
    ['security.d74_job_inputs_key_v1(uuid,text,integer,text)', 'c668014f359b55ad42d968b1003df8a4'],
    ['security.d74_job_settled_v1(uuid,uuid,text,integer,text)', 'd60fe3d8468e350d5dc31c6ec68051ef'],
    ['security.d74_row_unchanged_v1(uuid,uuid,text,integer,uuid,bigint,uuid,text)', 'c27be83ec39c4423b59a5dec45e9dfef'],
    ['security.d74_judgement_key_v1(uuid,uuid,text,integer,uuid,bigint,uuid,text)', 'e85d4b63017c281ecc1bfce9f550098c'],
    ['security.d74_job_judged_v1(uuid,uuid,text,integer,jsonb,text)', '9dd5f1a072d8a45324a27f67258e707e'],
    ['security.d74_fee_batch_v1(uuid,uuid,integer,integer)', '89917e1f111021d4eec5c883500bf938'],
    ['security.d74_intake_batch_v1(uuid,uuid,integer,integer)', 'b4485bd6f9c5ceeeb0ed34366cad9432'],
    ['security.d74_english_batch_v1(uuid,uuid,integer,integer)', 'f250a49556374b59f2bad64c66940b5a'],
    ['security.d74_english_test_batch_v1(uuid,uuid,integer,integer)', '26cc29aafa9dfadc067e9675aa21d730'],
    ['security.d74_proof_kind_pages_v1(uuid,uuid,text,integer)', '29cc358ba147c1635adc03f09ea8812e'],
  ]) expect(s).toContain(`('${sig}', '${md5}')`)
  expect(s).toContain('APPROVED BY NAME, in writing, by the Platform Admin on 11 Dec 2026 at 09:16 AEDT')
  expect(s).toContain('"Why, engine needs to admit the data of missing fees, find out exactly the reason of it not')
  expect(s).toContain('Platform Admin approval by name, 11 Dec 2026 08:04 AEDT')
  expect(s).toContain('is not found exactly % time(s)')
  expect(s).toMatch(/^-- Replaces: /m)
  expect(s).toMatch(/^-- Retires: /m)
  expect(s).not.toMatch(/\b(delete\s+from|drop\s+(table|column|function)|truncate)\b/i)
  expect(s).not.toMatch(/https?:\/\//)                                        // RULE 0.5: no catalogue value
  expect(s).not.toMatch(/cron\.|update\s+pipeline\.(manual_locks|work_resource_claims|module_golden_pages)|website_v2_|zoho_edge_/i) // reads holds, never changes them
})

test('a job is settled only while the write-side state of its refused rows is as it was judged, for every field', () => {
  const s = sql()
  expect(s).toContain('alter table pipeline.d74_job_judgements add column if not exists write_block_fp text;')
  expect(s).toContain('then j.write_block_fp is not distinct from security.d74_write_refusals_fp_v1(p_provider, p_job, p_field, p_year)')
  expect(s).toContain('and security.d74_write_refusals_fp_v1(p_provider, p_job, p_field, p_year) is null)')
  expect(s).toContain('write_block_fp = excluded.write_block_fp')
  // the holds that refuse a proved row and later clear
  expect(s).toContain('from pipeline.module_golden_pages g where g.provider_id = p_provider and g.module = p_field')
  expect(s).toContain('from pipeline.manual_locks l')
  expect(s).toContain("c.owner not like 'd74:%'")
  expect(s).toContain('from pipeline.coverage_course_pages p where p.course_id = p_course')
  for (const reason of ['NATIVE_FEE_ROW_REFUSED', 'NATIVE_FEE_IDENTITY_HELD', 'NATIVE_FEE_ROW_CONFLICT_OR_KEY_MISSING', 'NATIVE_ROW_REFUSED',
    'NATIVE_FENCE_OR_DUPLICATE', 'ELR_NATIVE_ROW_REFUSED', 'ELR_NATIVE_EVIDENCE_UNBOUND', 'MANUAL_LOCK', 'SUPERSEDE_ROLLED_BACK']) expect(s).toContain(`'${reason}'`)
})

test('a row refused at the write is judged again, in the same job too, once its judgement key changes', () => {
  const s = sql()
  expect(s).toContain('security.d74_write_block_fp_v1(p_provider,p_field,p_course)))$a$, 1);')
  expect(s).toContain('return held is distinct from security.d74_judgement_key_v1(p_provider, p_job, p_field, p_year, p_evidence, p_row, p_course, p_quote);')
  for (const field of ['fees', 'intakes', 'english']) {
    expect(s).toMatch(new RegExp(`security\\.d74_row_retry_due_v1\\(p_provider, ?p_job, ?'${field}'`))
  }
  expect((s.match(/or security\.d74_row_retry_due_v1\(/g) || []).length).toBe(4)  // fees, intakes, IELTS, other English tests
})

test('no re-proof of a value held from the same copy, and only the settings a judgement reads key the inputs', () => {
  const s = sql()
  expect(s).toContain('and not security.d74_page_value_held_v1(p_provider, p_job, p_kind, p_year, pg.evidence_id, pg.sha)')
  expect(s).toContain("lj.reason not in ('ADMITTED', 'FIELD_ALREADY_FILLED')")
  expect(s).toContain('rj.reader_build is distinct from cur.reader_build or security.d74_job_mapping_fp_v1(rj.id, p_provider) is distinct from cur.mapping')
  expect(s).toContain('o.rechecked_batch_id is null')
  expect(s).toContain("$a$security.d74_judgement_settings_fp_v1(p_field),")
  expect(s).toContain("array['seconds', 'minutes', 'hours', 'batches', 'pages', 'chunks', 'runs', 'rows', 'receipts', 'jobs', 'bytes']")
  expect(s).toContain("(p_field = 'fees' or s.key not like 'd74.fee\\_level.%')")
})
