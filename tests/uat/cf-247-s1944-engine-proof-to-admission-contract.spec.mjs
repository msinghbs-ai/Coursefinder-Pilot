// Guards: Engine-ProofToAdmission (Platform Admin named approval, 13 Dec 2026 18:34, PC-OD3-20261213-03): every stored container proof is queued and judged through the existing D74 writer on the next fast-path run, courses lacking the field first; post-commit validation apart from discovery; unchanged already-filled rows rest while the D74 judgement key is unchanged (refused rows keep the protected re-judge setting); shut gates and refusals rechecked only on change; native-key conflicts reviewed and re-verified only through the guarded route; proof-to-admission measures; no new schedule, no catalogue value
// CF-247 s1944. supabase/migrations/20261217000000_cf247_s1944_engine_proof_to_admission.sql
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const s = fs.readFileSync('supabase/migrations/20261217000000_cf247_s1944_engine_proof_to_admission.sql', 'utf8')
const fn = (name) => {
  const i = s.indexOf(`create or replace function security.${name}(`)
  expect(i, name).toBeGreaterThan(-1)
  return s.slice(i, s.indexOf('$f$;', i))
}

test('every live body it edits is md5-checked first, and each edit applies exactly once', () => {
  for (const f of ['d74_fee_batch_v1', 'd74_english_batch_v1', 'd74_intake_batch_v1', 'admit_field_candidates_v1', 'admit_intake_candidates_v1',
    'bulk_admit_tick_v1', 'platform_health_consolidated_v1', 'fee_identity_reverify_v1', 'd74_job_batches_v1', 'd74_validate_pending_v1']) {
    expect(s).toMatch(new RegExp(`s1944: security\\.${f}\\([^)]*\\) is not the reviewed body`))
  }
  expect(s).toMatch(/if v is distinct from '[0-9a-f]{32}' then raise exception/)
  expect(s).toContain('not found exactly once')
})

test('the D74 writers gain one test at the head of their proof selection and nothing else', () => {
  for (const [f, a] of [['fees', 'p'], ['english', 'p'], ['intakes', 'v']]) {
    expect(s).toContain(`security.admit_row_take_v1(p_provider,p_job,'${f}',p_year,${a}.evidence_id,${a}.row_number,${a}.course_id,${a}.quote)`)
  }
  // the writers are edited in place (never copied): one writer, one audit trail and one receipt per row
  expect(s).not.toMatch(/create\s+or\s+replace\s+function\s+security\.d74_/i)
  expect(s).toContain("s1944: the D74 build key did not move")
  // the pickers need real work, so a moved build key alone does not re-judge a job
  expect(s).toContain('and (cand.ready or cand.w > 0 or cand.ready_rows > 0)')
})

test('the row test: the fast path scope, and a rest only for unchanged already-filled rows', () => {
  const t = fn('admit_row_take_v1')
  expect(t).toContain("current_setting('admit.scope', true)")
  expect(t).toContain('(i.evidence_id = p_evidence or (p_course is not null and i.course_id = p_course))')
  expect(t).toContain("v_prev.reason = 'FIELD_ALREADY_FILLED'")
  expect(t).toContain('v_prev.judgement_key = security.d74_judgement_key_v1(')
  expect(t).toContain('not security.d74_official_link_recheck_ready_v1(')
  expect(t).toContain("'admit.filled_recheck_hours'")
  // refused rows are never rested here: the protected setting keeps governing them
  expect(t).not.toContain('d74.rejudge_unchanged_after_hours')
  expect(t).not.toMatch(/d74_write_refusal_reasons_v1/)
})

test('the fast path: validation first, then the existing D74 writer, missing first, time-bounded, no new schedule', () => {
  const t = fn('admit_ready_tick_v1')
  const v = t.indexOf('security.d74_validate_pending_v1(')
  const w = t.indexOf('security.d74_job_batches_v1(')
  expect(v).toBeGreaterThan(-1)
  expect(w).toBeGreaterThan(v)
  expect(t).toContain('for update skip locked')
  expect(t).toContain('order by (x.lacking > 0) desc, x.lacking desc, x.oldest, x.job_id')
  expect(t).toContain('security.d74_write_stop_v1(x.provider_id, x.field, v_year) is null and security.engine_pick_ok_v1(x.provider_id)')
  expect(t).toContain('if v_left is not null and v_left - v_margin < v_exp then v_deferred := v_deferred + 1; continue; end if;')
  expect(t).toContain("perform set_config('admit.scope', '', true);")
  expect(t).toContain("'VALIDATOR_QUALIFICATION_REQUIRED'")
  expect(t).toContain("reason = any (security.d74_write_refusal_reasons_v1())")
  expect(s).toContain("call_sql = 'select security.bulk_admit_tick_v1() || security.admit_ready_tick_v1()'")
  expect(s).not.toMatch(/cron\.schedule|insert\s+into\s+pipeline\.rollup_targets/i)
})

test('proofs are queued as they are stored, and a queue failure never stops the proof', () => {
  for (const g of ['admit_ready_capture_candidates_tg_v1', 'admit_ready_capture_rows_tg_v1']) {
    const t = fn(g)
    expect(t).toContain('from new_rows n')
    expect(t).toContain('on conflict (source, source_row_id) do nothing')
    expect(t).toContain('exception when others then')
  }
  expect(s).toContain('referencing new table as new_rows for each statement execute function security.admit_ready_capture_candidates_tg_v1()')
  expect(s).toContain('referencing new table as new_rows for each statement execute function security.admit_ready_capture_rows_tg_v1()')
})

test('shut gates and refusals are rechecked only on change, with no starvation', () => {
  expect(s).toContain("s.last_checked_at < now() - make_interval(mins => security.pipeline_num_v1('bulk_admit.recheck_minutes', 30)::integer)")
  expect(s).toContain('coalesce(s.last_checked_at, s.skipped_at), s.candidate_id')
  expect(fn('admit_ready_tick_v1')).toContain('j.judgement_key is distinct from security.d74_judgement_key_v1(')
})

test('native-key conflicts: a review list that changes nothing, and a guarded re-verification with caller and decision', () => {
  const l = fn('fee_native_conflicts_v1')
  expect(l).not.toMatch(/\b(update|insert|delete)\b/i)
  for (const c of ['LOCKED', 'GATE_REVIEW', 'VALUE_OR_BASIS_CONFLICT', 'SAME_TERMS_EVIDENCE_CHANGED', 'SAME_TERMS']) expect(l).toContain(`'${c}'`)
  const r = fn('fee_identity_reverify_v2')
  for (const g of ['NOT_UNVERIFIED', 'NOT_REPORTING_YEAR', 'MANUAL_LOCK', 'SOURCE_NOT_APPROVED', 'EVIDENCE_NOT_STORED', 'ANOTHER_ACTIVE_FEE', 'IDENTITY_NOT_PROVED', 'COMPETING_PROVEN_VALUE']) {
    expect(r).toContain(`'${g}'`)
  }
  expect(r).toContain("'decision', p_decision, 'by', p_by")
  expect(r).toContain("raise exception 'service_role required'")
  expect(s).toContain("'retiring', '{}', 'security.fee_identity_reverify_v2'")
})

test('measures come from stored times, every writer is counted', () => {
  const m = fn('proof_admission_measures_v1')
  for (const k of ["'proof_to_receipt_s'", "'proof_to_selected_s'", "'receipt_to_valid_s'", " oldest_wait_s", "'course_fields_per_hour'", "'courses_now_complete'", "'already_filled_share_pct'"]) {
    expect(m).toContain(k)
  }
  expect(m).toContain("e.action = 'pilot_write_v1'")
})

test('settings carry a label, range, unit and used_by; housekeeping; no catalogue value; nothing dropped', () => {
  for (const k of ['admit.ready_enabled', 'admit.ready_seconds', 'admit.ready_jobs_per_run', 'admit.validate_batches_per_run', 'admit.proof_wait_seconds',
    'admit.held_recheck_minutes', 'admit.held_checks_per_run', 'admit.filled_recheck_hours', 'admit.ready_course_reads_per_run', 'admit.ready_park_per_run',
    'admit.ready_backfill_days', 'bulk_admit.recheck_minutes']) {
    expect(s).toMatch(new RegExp(`\\('pipeline', '${k.replace('.', '\\.')}', '[^']+',`))
  }
  expect(s).toMatch(/^-- Replaces: /m)
  expect(s).toMatch(/^-- Retires: /m)
  for (const t of ['admit_ready_items', 'admit_ready_runs', 'admit_ready_job_timings']) expect(s).toContain(`comment on table pipeline.${t} is`)
  expect(s).not.toMatch(/^\s*(drop|delete|truncate)\b/im)
  expect(s).not.toMatch(/\.edu\.au|https?:\/\//i)
  expect(s).not.toMatch(/\b\d{6}[A-Z]\b/)
  // platform health files its issues under allowed areas
  expect(s).toContain("'boost:' || r.jobname, 'warning', 'scheduled jobs', ")
  expect(s).toContain("'layer4_backlog:pending', 'warning', 'admission', ")
})
