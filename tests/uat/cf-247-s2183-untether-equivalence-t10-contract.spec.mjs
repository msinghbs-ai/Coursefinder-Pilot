// Guards: CF-247 s2183 Untether-Equivalence (COORD-S1 release 192 §3; acceptance case T10): one malformed fee or start reading is held or listed, never corrected, and the other readings of the Admit now job are written
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217221000_cf247_s2183_untether_equivalence_t10.sql', 'utf8')
const code = MIG.replace(/^\s*--.*$/gm, '')
const DBT = fs.readFileSync('supabase/tests/s2183_untether_equivalence_t10.sql', 'utf8')

test('pre-flight: each replaced definition is the s2182 text read live, or the migration stops', () => {
  expect(code).toContain("md5(pg_get_functiondef('security.reader_job_admit_fees_v1(uuid,jsonb)'::regprocedure)) <> '1a5d357aed9ab96ac8375842c7920e51'")
  expect(code).toContain("md5(pg_get_functiondef('security.reader_job_admit_intakes_v1(uuid,jsonb)'::regprocedure)) <> '86e7ab05f8942099e81fe705ae0b18a6'")
})

test('fees: a malformed year or amount is left out and listed; the s2182 band and version rules stay', () => {
  expect(code).toContain("and (r.output->'fee'->>'year') ~ '^[0-9]{4}$'")
  expect(code).toContain("and (r.output->'fee'->>'amount' is null or r.output->'fee'->>'amount' ~ '^[0-9]{1,9}([.][0-9]{1,2})?$')")
  expect(code).toContain("'malformed_readings', coalesce((select jsonb_agg(r.evidence_id order by r.evidence_id) from pipeline.reader_job_item_results r")
  expect(code).toContain("= 'FEE_OUTSIDE_LEVEL_BAND', false) off_level")
  expect(code).toContain("and security.d74_job_mapping_active_v1(c.provider_id, p_job, 'fees')")
})

test('start dates: a malformed date or year is held malformed_reading; the others go on', () => {
  expect(code).not.toContain("(x.v->>'date')::date d, (x.v->>'year')::int y,")
  expect(code).toContain("case when pg_input_is_valid(x.v->>'date', 'date') then (x.v->>'date')::date end d,")
  expect(code).toContain("elsif r.malformed then v_res := jsonb_build_object('outcome', 'held', 'reason', 'malformed_reading');")
  expect(code).toContain("security.d74_job_mapping_active_v1(c.provider_id, p_job, 'intakes') active")
})

test('housekeeping; no catalogue value; G3 untouched; nothing deleted; the rolled-back test covers each case', () => {
  expect(MIG).toMatch(/^-- Replaces: /m)
  expect(MIG).toMatch(/^-- Retires: /m)
  expect(code.match(/CREATE OR REPLACE FUNCTION/g)).toHaveLength(2)
  expect(code).not.toMatch(/\bdelete\s+from\b|\bdrop\s+(function|table)\b|\btruncate\b|create\s+temp/i)
  expect(code).not.toMatch(/website_v2_|website_edge_|website_api_v2_|zoho_edge_|svc_website_settings_v1/)
  expect(code).not.toMatch(/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}|\b\d{6}[A-Z]\b|https?:\/\/[a-z0-9-]+\.|'\d{4}-\d{2}-\d{2}'/i)  // RULE 0 §5
  for (const k of ['(a)', '(b)', '(c)']) expect(DBT).toContain(k)
  expect(DBT).toContain("raise exception 'CF-DBTEST-PASSED")
})
