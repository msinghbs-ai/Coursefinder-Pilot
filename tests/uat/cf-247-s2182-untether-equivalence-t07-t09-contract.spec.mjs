// Guards: CF-247 s2182 Untether-Equivalence (COORD-S1 releases 187 §1 and §2, 189 §1, 190 §1; acceptance cases T07 and T09): D74 replaces a changed fee after the shared writer's slot rule; Admit now asks D74's level band for fees and writes a field only from a reading made with that field's active settings version
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217220000_cf247_s2182_untether_equivalence_t07_t09.sql', 'utf8')
const code = MIG.replace(/^\s*--.*$/gm, '')
const DBT = fs.readFileSync('supabase/tests/s2182_untether_equivalence_t07_t09.sql', 'utf8')

test('pre-flight: each replaced or relied-on definition is the one read live, or the migration stops', () => {
  for (const [fn, md5] of [
    ['security.d74_fee_batch_v1(uuid,uuid,integer,integer)', '76f654e74946fee37d9d469112965512'],
    ['security.reader_job_admit_fees_v1(uuid,jsonb)', 'aa0d81858c69b4b4112579dbb7ae1e80'],
    ['security.reader_job_admit_intakes_v1(uuid,jsonb)', 'c1fabb100d4b29ea04fc222870bd1242'],
    ['security.d74_job_mapping_active_v1(uuid,uuid,text)', 'b140ee6ef115fc255f182832a76fd54f'],
    ['security.d74_fee_level_reason_v2(uuid,numeric,text)', '190ca5e5193509177399d377a472a396'],
  ]) expect(code).toContain(`md5(pg_get_functiondef('${fn}'::regprocedure)) <> '${md5}'`)
})

test('T07 (a): D74 rolls back its replacement only while an old value is still live (or there was none)', () => {
  expect(code).not.toContain('if sup_n=0 or sup_n<>jsonb_array_length(sup_before) then raise')
  expect(code).toContain("where f.status='active' and f.id in (select (x->>'id')::uuid from jsonb_array_elements(sup_before) x);")
  expect(code).toContain("if sup_n>0 or jsonb_array_length(sup_before)=0 then raise exception 's1805: the live fee was not superseded'; end if;")
})

test('T07 (b): Admit now holds a fee outside the level band with D74 reason, never writes it; a period with no band is written as before', () => {
  expect(code).toContain("coalesce(b.output->>'fee_period', 'year')) = 'FEE_OUTSIDE_LEVEL_BAND', false) off_level")
  expect(code).toContain("filter (where not k.off_level and (not k.sy or coalesce((k.ck->>'ok')::boolean, false)))")
  expect(code).toContain("'reason', case when k.off_level then 'FEE_OUTSIDE_LEVEL_BAND' else k.ck->>'reason' end")
  expect(code).toContain("filter (where k.off_level or k.sy and not coalesce((k.ck->>'ok')::boolean, false))")
  expect(code).not.toContain("'FEE_LEVEL_BAND_MISSING'")
})

test('T09: both Admit now writers ask D74 question for their own field; no other version is used instead', () => {
  expect(code).toContain("and security.d74_job_mapping_active_v1(c.provider_id, p_job, 'fees')")
  expect(code).toContain("'mapping_version_held', coalesce((select jsonb_agg(distinct m->>'provider_id') from pipeline.reader_job_manifests mf")
  expect(code).toContain("security.d74_job_mapping_active_v1(c.provider_id, p_job, 'intakes') active")
  expect(code).not.toContain("m.module = 'intakes' and m.active_version is not null) active")
  expect(code).toContain("'held', 'reason', 'module_not_active'")
})

test('housekeeping; no catalogue value; G3 untouched; nothing deleted; the rolled-back test covers each case', () => {
  expect(MIG).toMatch(/^-- Replaces: /m)
  expect(MIG).toMatch(/^-- Retires: /m)
  expect(code.match(/CREATE OR REPLACE FUNCTION/g)).toHaveLength(3)
  expect(code).not.toMatch(/\bdelete\s+from\b|\bdrop\s+(function|table)\b|\btruncate\b|create\s+temp/i)
  expect(code).not.toMatch(/website_v2_|website_edge_|website_api_v2_|zoho_edge_|svc_website_settings_v1/)
  expect(code).not.toMatch(/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}|\b\d{6}[A-Z]\b|https?:\/\/[a-z0-9-]+\./i)  // RULE 0 §5
  for (const k of ['(p)', '(a)', '(b)', '(c)', '(d)']) expect(DBT).toContain(k)
  expect(DBT).toContain("raise exception 'CF-DBTEST-PASSED")
})
