// Guards: CF-247 s1403 (PC-20261130-0858-GDAM-PARALLEL items 1 and 2): isolated GDAM adapters, new functions only. A provider entry matrix (domain aer, scope provider_minimum) reaches the existing writer public.svc_entry_matrix_record only when every row prints its country, qualification, minimum (value with scale) and study level in quotes proved on the provider's registered source's stored copy; unchanged, running, pending-review and locked cases hold. The scholarship gate is write-free and holds unless the award page proves the title, an international audience not negated, a current round and any value it states; publication stays with the Platform Admin
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const m = fs.readFileSync('supabase/migrations/20261202020000_cf247_s1403_gdam_matrix_scholarship_adapters.sql', 'utf8')
const code = m.split('\n').filter((l) => !/^\s*--/.test(l)).join('\n')
const fx = JSON.parse(fs.readFileSync('tests/fixtures/gdam/s1403-adapter-outcomes.json', 'utf8'))
const byCase = Object.fromEntries(fx.cases.map((c) => [c.case, c]))

test('only new functions: no shared function, domain list, constraint, queue, job or table change', () => {
  const made = [...code.matchAll(/create or replace function (security\.[a-z0-9_]+)/g)].map((x) => x[1]).sort()
  expect(made).toEqual(['security.gdam_entry_matrix_admit_v1', 'security.gdam_printed_v1', 'security.gdam_proof_v1', 'security.gdam_scholarship_gate_v1'])
  expect(code).not.toMatch(/structured_intake_(record|field_admit|facts_check|domains)_v1\s*\(/)
  expect(code).not.toMatch(/alter table|create table|cron\.|rollup_targets|admin_job_kinds|drop |delete from/i)
  for (const f of ['gdam_entry_matrix_admit_v1(uuid, jsonb)', 'gdam_scholarship_gate_v1(uuid, jsonb)', 'gdam_proof_v1(jsonb, jsonb, int)']) expect(code).toContain(`revoke all on function security.${f} from public, anon, authenticated;`)
  expect(code).toContain("'0d8968e7c9efb2623333a2ec51abc790'")
  expect(code).toContain("'4084041279e0eba76c5f3cbd985e7fbe'")
  expect(m).toMatch(/^-- Replaces: nothing/m)
  expect(m).toMatch(/^-- Retires: nothing/m)
})

test('matrix adapter: the existing writer, each printed fact proved, one stored copy, one run per copy with history', () => {
  expect(code).toContain("v_res := public.svc_entry_matrix_record(v_run, jsonb_build_object('reader', v_x, 'worker', 'gdam', 'rows', v_rows")
  expect(code).toContain("security.pipeline_num_v1('structured_intake.confidence_verified', 0.9)")
  for (const s of ['the country %s is not printed in its quote', 'the qualification is not printed in its quote', 'the minimum is not printed in its quote',
    'the minimum value and its scale are not both stated and printed', 'the study level is not printed in its quote or a proved heading quote',
    'its quote is on another stored copy than row 1', 'HELD:SOURCE_NOT_REGISTERED', 'HELD:MANUAL_LOCK', 'HELD:READ_WAITING', 'HELD:UNCHANGED', 'HELD:READ_RUNNING']) expect(code).toContain(s)
  expect(code).toContain("set previous_results = previous_results || jsonb_build_array(jsonb_build_object('state', state, 'error', error, 'result', result")
  expect(code).toContain("'completeness', jsonb_build_object('status', case when coalesce((f->>'complete')::boolean, false) then 'complete' else 'partial' end")
})

test('scholarship gate: write-free, provider-page rules on proved award-page quotes, values never invented', () => {
  const gate = code.slice(code.indexOf('create or replace function security.gdam_scholarship_gate_v1'), code.indexOf('comment on function security.gdam_scholarship_gate_v1'))
  expect(gate).toContain('language plpgsql stable security definer')
  expect(gate).not.toMatch(/\b(insert|update|delete)\b/i)
  expect(gate).toContain("security.url_on_provider_sites(f->>'award_url', i.provider_id)")
  expect(gate).toContain('HELD:AUDIENCE: a proved quote excludes international students')
  expect(gate).toContain("v_today date := (now() at time zone 'Australia/Melbourne')::date")
  expect(gate).toContain("v_value := jsonb_build_object('kind', 'text_only');")
  expect(gate).toContain("'writer', 'security.scholarship_admit_from_provider_page_v1'")
})

test('qualified outcomes (scratch PostgreSQL 16, real TAFE rows and real held scholarship items)', () => {
  expect(fx.cases).toHaveLength(20)
  expect(byCase['matrix positive (HE + VET China rows)'].status).toBe('proposed')
  expect(fx.cases.filter((c) => c.case.startsWith('matrix') && c.status !== 'held').map((c) => c.case)).toEqual(['matrix positive (HE + VET China rows)'])
  expect(byCase['scholarship synthetic positive (title + international quote added)'].status).toBe('ready')
  expect(fx.cases.filter((c) => c.case.startsWith('scholarship') && c.status !== 'held')).toHaveLength(1)
  expect(byCase['scholarship closed round (Divinity 15 Nov 2026 shape)'].reason).toBe('HELD:EDITION: the application round closed 2026-11-15')
  expect(byCase['scholarship real Sydney MD item (title and international not in its quotes)'].reason).toMatch(/^HELD:NAME_NOT_IN_QUOTE/)
  expect(fx.sequence.map((s) => s.reason.split(':')[0])).toEqual(['HELD', 'PROPOSED on the same run; attempts 2; previous_results keeps the failed reading', 'HELD', 'HELD'])
})
