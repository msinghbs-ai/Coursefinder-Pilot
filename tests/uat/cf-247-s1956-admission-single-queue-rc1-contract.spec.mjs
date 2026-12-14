// Guards: Engine-AdmissionSingleQueue (Platform Admin by name, 14 Dec 2026 22:55 AEDT) items 7 and 8: the offer trace keeps the keys it claimed whatever settlement does to run_id; an existing-year fee change opens one Layer 4 review and keeps the held fee until approval; the configuration baseline export is read-only, bounded and stored only encrypted.
// CF-247 s1956. supabase/migrations/20261217150000_cf247_s1956_engine_admission_single_queue_rc1.sql; database cases tests/fixtures/s1956 (workflow admission-single-queue-test.yml).
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const M = fs.readFileSync('supabase/migrations/20261217150000_cf247_s1956_engine_admission_single_queue_rc1.sql', 'utf8')
const S1955 = fs.readFileSync('supabase/migrations/20261217140000_cf247_s1955_engine_admission_decision_consolidation.sql', 'utf8')
const between = (s, start, tag) => { const i = s.indexOf(start); const j = s.indexOf(tag, i) + tag.length; return s.slice(j, s.indexOf(tag, j)) }
const tickOf = (s) => between(s, 'create or replace function security.admit_ready_tick_v1', '$f$')

test('guarded forward migration: the reviewed s1955 tick, no d74_* body, an unmoved build key, nothing dropped', () => {
  expect(M).toMatch(/^-- Replaces: security\.admit_ready_tick_v1/m)
  expect(M).toMatch(/^-- Retires: /m)
  expect(M).toContain("is distinct from '31ccb6466b359f578ca6d178d0321c76' then raise exception")
  expect(M).toContain("raise exception 's1956: the D74 build key moved'")
  expect(M).not.toMatch(/create (or replace )?function security\.d74_/i)
  expect(M).not.toMatch(/^\s*(drop|delete|truncate)\b/im)
})

test('item 7: the tick changes only in the claim, the trace and the parked-fee call; the trace reads the claimed ids', () => {
  const before = tickOf(S1955), after = tickOf(M)
  expect(after).toContain('returning i.id)\n    select coalesce(array_agg(c.id order by c.id), \'{}\'::bigint[]), count(*) into v_cids, v_cj from c;')
  expect(after).toContain('where i.id = any(v_cids) group by 1) x),')
  expect(after).toContain('select x.id from unnest(v_cids) x(id)')
  expect(after).not.toMatch(/where i\.run_id = v_run and \(i\.provider_id, i\.job_id, i\.field\) = \(g\.provider_id, g\.job_id, g\.field\) group by 1/)
  // every settlement statement is the s1955 text
  for (const s of ["settled_by = 'proof_wait', run_id = null", "settled_by = 'writer_state', checked_at = now(), updated_at = now()", "settled_by = 'continuation'",
                   'security.admit_no_decision_settle_v1(v_run, g.provider_id, g.job_id, g.field, v_year, r, v_cutoff)'])
    expect(after.split(s).length, s).toBe(before.split(s).length)
})

test('item 8: a different proved fee opens one Layer 4 review; the held fee changes only by its approval; a switch turns it off', () => {
  const f = between(M, 'create or replace function security.admit_fee_change_review_v1', '$function$')
  expect(f).toContain("security.pipeline_num_v1('admit.fee_change_layer4_on', 1) < 1")
  expect(f).toContain("if (r.held->0->>'amount')::numeric = v_amt then v_same := v_same + 1; continue; end if;")
  // compared as the fee writer stores it: annualised; another basis (per session, per semester, whole course) is never a change
  expect(f).toContain("v_ann := security.fee_annualise_v1(r.amount, coalesce(nullif(r.period, ''), 'year'), null, r.course_years);")
  expect(f).toContain("or coalesce(r.held->0->>'basis', '') not in ('annual', 'indicative_annual') then")
  expect(f).toContain("l.status in ('pending', 'more_evidence')")
  expect(f).not.toMatch(/\b(update|insert into|delete from)\s+catalogue\./i)
  expect(M).toContain("'pipeline', 'admit.fee_change_layer4_on', 'Admission: send existing-year fee changes to Layer 4'")
  expect(M).toContain("raise exception 's1956: layer4_tuition_apply_impl source anchor not found once'")
  expect(M).toContain("raise exception 's1956: layer4_tuition_apply_impl insert anchor not found once'")
  expect(M).toContain("if v_item.layer2_state->>''source'' = ''admit_fee_change_review_v1'' and v_fee is not null then")
  expect(tickOf(M)).toContain('perform security.admit_fee_change_review_v1(v_fee_parked);')
  // the item takes the tuition route the Layer 4 decision applies (security.layer4_review_decide_impl -> layer4_tuition_apply_impl)
  expect(f).toContain("'provider_current_tuition_validation', r.evidence_id, r.held->0,")
})

test('a missing value is never settled ADMITTED because the same job decided it earlier (PC-V73-20261215-35)', () => {
  const s = between(M, 'create or replace function security.admit_no_decision_settle_v1', '$function$')
  expect(M).toContain("if v is distinct from '67a441ad23d41ca4efaa04bf17461f58' then raise exception 's1956: security.admit_no_decision_settle_v1")
  expect(s).toContain("(pj.reason in ('ADMITTED', 'FIELD_ALREADY_FILLED') and i.course_id is not null")
  expect(s).toContain("reason = case when m.gone then 'ADMITTED_VALUE_MISSING' else")
  expect(s).not.toMatch(/'judged'|'written'|receipt_id\s*=|receipt_ids\s*=/)
  const refusals = fs.readFileSync('supabase/migrations/20261215030000_cf247_d74_retry_after_hold_clears.sql', 'utf8')
  for (const r of ['ADMITTED_VALUE_MISSING', 'FEE_CHANGE_LAYER4_REVIEW']) expect(refusals).not.toContain(`'${r}'`)
})

test('configuration baseline: read-only, bounded, index-safe slice, personal columns dropped, stored only encrypted', () => {
  const py = fs.readFileSync('scripts/ci/config-baseline-export.py', 'utf8')
  const wf = fs.readFileSync('.github/workflows/db-schema-dump.yml', 'utf8')
  expect(py).toMatch(/^# Guards: Engine-AdmissionSingleQueue/)
  expect(py).toContain("'read_only': True")
  expect(py).toContain("set local statement_timeout = '55s'; ")
  expect(py).toContain('if time.time() > BUDGET or fails >= 3:')
  expect(py).toMatch(/COLUMN = re\.compile\(r'\(email\|phone/)
  expect(wf).toContain('openssl pkeyutl -encrypt -pubin')
  expect(wf).toContain("if: inputs.mode == 'config'")
  expect(wf).not.toMatch(/upload-artifact[\s\S]*config-baseline/)
  const plan = JSON.parse(fs.readFileSync('scripts/ci/config-baseline-tables.json', 'utf8'))
  for (const t of plan) expect(t.table, JSON.stringify(t)).not.toMatch(/(^auth\.|^private\.|^vault\.|contact|user|profile|student|feedback|secret|token|password)/)
})

test('the database cases run on every change to this release (isolated PostgreSQL, before and after)', () => {
  const wf = fs.readFileSync('.github/workflows/admission-single-queue-test.yml', 'utf8')
  expect(wf).toMatch(/^# Guards: Engine-AdmissionSingleQueue/)
  expect(wf).toContain('bash tests/fixtures/s1956/run.sh')
  const exp = fs.readFileSync('tests/fixtures/s1956/expected.tsv', 'utf8')
  for (const c of ['t1_proof_wait_trace', 't2_retry_trace', 'r1_missing_after_admitted', 'f1_changed', 'f2_identical', 'f3_switch_off']) expect(exp, c).toMatch(new RegExp(`^${c}\\t`, 'm'))
})
