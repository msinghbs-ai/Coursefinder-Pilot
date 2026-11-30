// Guards: CF-247 s1403 (PC-20261130-0858-GDAM-PARALLEL items 1 and 2): isolated GDAM adapters, new functions only. A provider entry matrix (domain aer, scope provider_minimum) reaches the existing writer public.svc_entry_matrix_record only when every row prints its country, qualification, minimum (value with scale) and study level in quotes proved on the provider's registered source's stored copy; unchanged, running, pending-review and locked cases hold. A scholarship package goes to the existing lifecycle writer security.scholarship_ai_apply_v1 (admit through a discovered page candidate, re-apply, withdraw) only with its title, international audience (a students phrase, not negated, never the title), value, close date, levels, named courses or withdrawal words each proved on its own award-page quote; an admitted award keeps the page facts the package does not restate; publication stays with the Platform Admin
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const m = fs.readFileSync('supabase/migrations/20261202020000_cf247_s1403_gdam_matrix_scholarship_adapters.sql', 'utf8')
const code = m.split('\n').filter((l) => !/^\s*--/.test(l)).join('\n')
const fx = JSON.parse(fs.readFileSync('tests/fixtures/gdam/s1403-adapter-outcomes.json', 'utf8'))
const byCase = Object.fromEntries(fx.cases.map((c) => [c.case, c]))

test('only new functions: no shared function, domain list, constraint, queue, job or table change', () => {
  const made = [...code.matchAll(/create or replace function (security\.[a-z0-9_]+)/g)].map((x) => x[1]).sort()
  expect(made).toEqual(['security.gdam_entry_matrix_admit_v1', 'security.gdam_printed_v1', 'security.gdam_proof_v1', 'security.gdam_scholarship_admit_v1'])
  expect(code).not.toMatch(/structured_intake_(record|field_admit|facts_check|domains)_v1\s*\(/)
  expect(code).not.toMatch(/alter table|create table|cron\.|rollup_targets|admin_job_kinds|drop |delete from/i)
  for (const f of ['gdam_entry_matrix_admit_v1(uuid, jsonb)', 'gdam_scholarship_admit_v1(uuid, jsonb)', 'gdam_proof_v1(jsonb, jsonb, int)']) expect(code).toContain(`revoke all on function security.${f} from public, anon, authenticated;`)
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

test('scholarship adapter: the existing lifecycle writer, every fact on its own proved quote, nothing cleared by omission', () => {
  const fn = code.slice(code.indexOf('create or replace function security.gdam_scholarship_admit_v1'), code.indexOf('comment on function security.gdam_scholarship_admit_v1'))
  expect(fn).toContain('v_res := security.scholarship_ai_apply_v1(v_e);')
  expect(code).toContain("'e7d06196079482462df8128241b526be'")
  expect(fn).toContain("q_aud is distinct from q_name")
  expect(fn).toContain("'HELD:WITHDRAWAL_NOT_PROVED: no proved quote says the award is no longer offered'")
  expect(fn).toContain("'HELD:NO_CANDIDATE: the award page is not a discovered page candidate of the provider (discovery finds it first)'")
  expect(fn).toContain("v_withdraw := coalesce(f->>'offered', 'yes') = 'no';")
  expect(fn).toContain("'carried_from_page_facts', to_jsonb(v_carry)")
  // S3 N05 and N10: another award's name holds; a proved or carried value that differs from the held value holds for a person (never a silent correction)
  expect(fn).toContain("'HELD:IDENTITY: the package names ' || v_name || ', the award at this page is ' || s_cur.name")
  expect(fn).toContain("'HELD:VALUE_CONFLICT: the ' || case when 'value' = any (v_carry) then 'page-facts' else 'proved' end")
  expect(fn).toContain("to_char(v_close, 'DD/MM/YYYY')")
  expect(fn).toContain("v_today date := (now() at time zone 'Australia/Melbourne')::date")
  // no publication change and no new candidate source
  expect(fn).not.toMatch(/publication_status\s*=|insert into pipeline\.scholarship_page_candidates/)
})

test('qualified outcomes: matrix on scratch PostgreSQL 16, both adapters rehearsed live with the real writers (rolled back)', () => {
  expect(fx.cases).toHaveLength(12)
  expect(byCase['matrix positive (HE + VET China rows)'].status).toBe('proposed')
  expect(fx.cases.filter((c) => c.case.startsWith('matrix') && c.status !== 'held').map((c) => c.case)).toEqual(['matrix positive (HE + VET China rows)'])
  const live = Object.fromEntries(fx.live_rehearsal.map((c) => [c.n, c.result]))
  expect(live[3]).toMatch(/^PROPOSED via public\.svc_entry_matrix_record: 2 rows/)
  expect(live[5]).toMatch(/declined: change_of_admitted_table/)
  expect(live[7]).toBe('admitted; links kept 242 (removed 0), changes none')
  expect(live[10]).toBe('HELD:AUDIENCE')
  expect(live[12]).toMatch(/^withdrawn by security\.scholarship_admission_withdraw_v1/)
  const s3 = Object.fromEntries(fx.s3_fixtures.map((c) => [c.id, c.result]))
  expect(s3.N10).toMatch(/^HELD:VALUE_CONFLICT/)
  expect(s3.N10b).toMatch(/^HELD:VALUE_CONFLICT/)
  expect(s3.N05).toBe('HELD:IDENTITY')
  expect(s3['U-equal']).toMatch(/links kept 242, removed 0/)
  expect(fx.sequence.map((s) => s.reason.split(':')[0])).toEqual(['HELD', 'PROPOSED on the same run; attempts 2; previous_results keeps the failed reading', 'HELD', 'HELD'])
})
