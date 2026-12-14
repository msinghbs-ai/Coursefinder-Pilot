// Guards: Engine-AdmissionDecisionConsolidation and Engine-NoDecisionRequeue (Platform Admin named approvals, 14 Dec 2026, PC-V73-20261214-25 and -26): one exact registration match and one exact earlier-decision lookup; a missing writer decision is never a judgement; bounded new offers only for an eligible intake row; no d74_* body, build key, eligibility or historical key changes.
// CF-247 s1955. supabase/migrations/20261217140000_cf247_s1955_engine_admission_decision_consolidation.sql; database cases tests/fixtures/s1955 (workflow admission-decision-consolidation-test.yml).
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const M = fs.readFileSync('supabase/migrations/20261217140000_cf247_s1955_engine_admission_decision_consolidation.sql', 'utf8')
const S1954 = fs.readFileSync('supabase/migrations/20261217130000_cf247_s1954_engine_admission_stage_trace.sql', 'utf8')
const S1737 = fs.readFileSync('supabase/migrations/20261213147500_cf247_s1737_d74_downstream_requests.sql', 'utf8')
const between = (s, start, tag) => { const i = s.indexOf(start); const j = s.indexOf(tag, i) + tag.length; return s.slice(j, s.indexOf(tag, j)) }
const tickOf = (s) => between(s, 'create or replace function security.admit_ready_tick_v1', '$f$')

test('guarded forward migration: reviewed bodies, the writer match text, no d74_* body and an unmoved D74 build key', () => {
  expect(M).toMatch(/^-- Replaces: security\.admit_ready_tick_v1 \(prosrc md5 482f964846bc5776860e735c763bb2e4/m)
  expect(M).toMatch(/^-- Retires: /m)
  expect(M).toContain("if v is distinct from '482f964846bc5776860e735c763bb2e4' then raise exception")
  expect(M).toContain("if v is distinct from '3dde24b1d9fbd14ee46c340b82af5b73' then raise exception")
  expect(M).toContain("raise exception 's1955: the D74 build key moved'")
  // no security.d74_* function is created or replaced (each one feeds the D74 build key and would re-judge every job)
  expect(M).not.toMatch(/create (or replace )?function security\.d74_/i)
  expect(M).not.toMatch(/^\s*(drop|delete|truncate)\b/im)
})

test('the tick changes only in step 3 (shared match) and step 5b (shared settlement); every other line is s1954', () => {
  const before = tickOf(S1954), after = tickOf(M)
  const cut = (s) => s
    .replace(/\n  v_nd jsonb;[^\n]*/, '')
    .replace(/    -- s1955: the exact match is the shared[^\n]*\n/, '')
    .replace(/             \(select \(array_agg\(distinct m\.course_id\)\)\[1\][\s\S]*?having count\(distinct m\.course_id\) = 1\)/, 'IDENTITY')
    .replace(/             \(select \(array_agg\(distinct cc\.id\)\)\[1\][\s\S]*?having count\(distinct cc\.id\) = 1\)/, 'IDENTITY')
    .replace(/\n    v_nd := null;/, '')
    .replace(/    else\n      -- s1955 Engine-AdmissionDecisionConsolidation[\s\S]*?      end;\n/, 'SETTLE\n')
    .replace(/    else\n      -- a complete pass left the proof untouched[\s\S]*?from prior p where i\.id = p\.item_id;\n/, 'SETTLE\n')
    .replace(", 'no_decision', v_nd,", ',')
  expect(cut(after)).toBe(cut(before))
  expect(after).toContain('cross join lateral security.admit_cricos_courses_v1(n.provider_id, x.output->>\'cricos\') m(course_id)')
  expect(after).toContain('security.admit_no_decision_settle_v1(v_run, g.provider_id, g.job_id, g.field, v_year, r, v_cutoff)')
  expect(after).not.toContain("'NO_ROW_OFFERED'")
})

test('one exact registration match: the shared function states the intake writer\'s own rule, with no fallback added to the queue', () => {
  const shared = between(M, 'create or replace function security.admit_cricos_courses_v1', '$function$')
  const writer = S1737.slice(S1737.indexOf('      with printed_code as materialized ('), S1737.indexOf('      ), candidates as ('))
  const norm = (s) => s.replace(/--[^\n]*/g, '').replace(/\s+/g, '').replace(/upper\(result\.output->>'cricos'\)|upper\(p_code\)/, 'CODE')
    .replace(/withprinted_codeasmaterialized\(/, '').replace(/selectdistinctc\.idcourse_id/, 'selectdistinctc.id')
  expect(norm(shared)).toBe(norm(writer))
  // the guard requires the writer's copy, verbatim and once, before anything is replaced
  expect(M).toContain("if (length(v) - length(replace(v, w, ''))) / length(w) <> 1 then")
  // the queue does not take the writer's fallbacks (official-link recheck, configured course code): eligibility is not broadened
  expect(tickOf(M)).not.toMatch(/official_link_recheck|course_code_pattern|course_links/)
})

test('a missing writer decision is never a judgement, never an admission, and retries are bounded settings', () => {
  const settle = between(M, 'create or replace function security.admit_no_decision_settle_v1', '$function$')
  expect(settle).not.toMatch(/'judged'|'written'|receipt_id\s*=|receipt_ids\s*=/)
  expect(settle).not.toMatch(/\b(insert into|update)\s+(catalogue\.|pipeline\.(d74_|pilot_write))/i)
  expect(settle).toContain("security.pipeline_num_v1('admit.no_decision_max_offers', 3)")
  expect(settle).toContain("security.pipeline_num_v1('admit.no_decision_backoff_seconds', 300)")
  expect(settle).toContain("coalesce(m.reason, 'PRIOR_DISPOSITION_NO_REASON')")
  // only an eligible (or unmeasured for time) intake row is offered again; known holds are held
  expect(settle).toContain("when k.now_row in ('eligible', 'unmeasured') and i.offers < v_cap then 'NO_WRITER_DECISION_RETRY'")
  for (const k of ['admit.no_decision_max_offers', 'admit.no_decision_backoff_seconds'])
    expect(M).toMatch(new RegExp(`'pipeline', '${k.replace(/\./g, '\\.')}', '[^']+', '[^']+',\\s*'number', to_jsonb\\(\\d+\\), \\d+, \\d+, '\\w+', \\d+, 'D74 checks', 'security\\.admit_no_decision_settle_v1 \\(s1955\\)'`))
  // the held recheck (tick step 2) wakes only write refusals; the new reasons are not among them, so nothing loops
  const refusals = fs.readFileSync('supabase/migrations/20261215030000_cf247_d74_retry_after_hold_clears.sql', 'utf8')
  for (const r of ['NO_WRITER_DECISION', 'NO_WRITER_DECISION_RETRY', 'NO_WRITER_DECISION_AFTER_RETRIES', 'NO_WRITER_ROW', 'PRIOR_DISPOSITION_NO_REASON'])
    expect(refusals).not.toContain(`'${r}'`)
})

test('one exact earlier-decision lookup for settlement and diagnosis; exact before any display limit; no quote returned', () => {
  const prior = between(M, 'create or replace function security.admit_prior_decision_v1', '$function$')
  expect(prior).toContain('(p_course is null or d.course_id = p_course)')
  expect(prior).toContain("(p_field <> 'intakes' or p_ordinal is null or d.row_number = p_ordinal)")
  expect(prior).toContain('order by (b.job_id = p_job) desc, b.created_at desc')
  const d = between(M, 'create or replace function security.admission_item_diagnose_v1', '$d$')
  expect(d).toContain('security.admit_prior_decision_v1(i.provider_id, i.job_id, i.field, i.reporting_year, i.evidence_id, i.course_id, i.ordinal)')
  expect(d).toContain("v_mine := (select x from jsonb_array_elements(v_all) x where (x->>'row')::bigint = i.ordinal limit 1);  -- exact, before the display limit")
  expect(d).toContain('coalesce(security.current_role_rank(), 0) < 6')
  expect(d).not.toMatch(/'quote'|p\.quote|x\.quote|'value'/)
  for (const v of ['row_decided_in_other_job', 'row_held_now_by_its_evidence', 'row_eligible_not_yet_decided', 'row_already_decided_earlier'])
    expect(d, v).toContain(`'${v}'`)
})

test('the database cases run on every change to this release (isolated PostgreSQL, before and after)', () => {
  const wf = fs.readFileSync('.github/workflows/admission-decision-consolidation-test.yml', 'utf8')
  expect(wf).toMatch(/^# Guards: Engine-AdmissionDecisionConsolidation/)
  expect(wf).toContain("'supabase/migrations/20261217140000_cf247_s1955_engine_admission_decision_consolidation.sql'")
  expect(wf).toContain("'tests/fixtures/s1955/**'")
  expect(wf).toContain('bash tests/fixtures/s1955/run.sh')
  const exp = fs.readFileSync('tests/fixtures/s1955/expected.tsv', 'utf8')
  for (const c of ['m1_no_prior', 'm2_null_reason', 'm3_hold', 'm4_other_course', 'm5_other_job', 'm6_other_ordinal', 'm7_exact_after_50', 'm8_other_year',
                   'i2_conflicting_codes', 'i5_two_results_same_code', 'i6_no_cricos_university_code_only', 'f2_two_intakes_one_decided', 'w7_manual_lock', 'f1_field_held',
                   's1_eventual_success', 's2_exhausted_cap', 's3_restart_before_wait', 's4_repeat_delivery', 's5_no_false_admission'])
    expect(exp, c).toMatch(new RegExp(`\\t${c}\\t`))
})
