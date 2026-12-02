// Guards: CF-247 s1538 (Platform Admin prompt 2 Dec 2026 20:12 AEDT, intakes and fees gap closure; answers 20:30 AEDT): fees in the
// completeness ledger keyed by course, year, audience, currency and basis; the work fence on intake and fee writes (a held claim fences other
// writers like a manual lock; a stale claim raises STALE_CLAIM; Run now of intake-dates-apply claims its cohort); re-queue of a reason group
// only after a rule change, never for hard holds, locks, Layer 4 or a waiting start rule, and paid replays only inside the spend check;
// fee-reader and fid-det-sweep folded into the lane dispatcher with an immediate cutover (0 new cron); nothing dropped or deleted.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const SQL = fs.readFileSync('supabase/migrations/20261212050000_cf247_s1538_intakes_fees_gap_closure.sql', 'utf8')

test('fee ledger: own scope key, no AER thresholds, capture on every change', () => {
  expect(SQL).toContain("select jsonb_build_object('v', 1, 'audience', p_audience, 'fee_year', p_year, 'currency', p_currency, 'basis', p_basis);")
  expect(SQL).toContain("insert into pipeline.mdg_field_bits (domain, field, bit) values ('fees', 'amount', 0), ('fees', 'currency', 1), ('fees', 'basis', 2)")
  expect(SQL).toContain('create or replace trigger course_fees_mdg_capture after insert or update or delete on catalogue.course_fees')
  expect(SQL).not.toMatch(/0\.8\b|aer\.admission|quote_min/)
})

test('fence: held claims fence other writers like a lock, stale claims raise, Run now claims its cohort', () => {
  expect(SQL).toContain("return null;  -- not written while another owner holds it, as for a manual lock")
  expect(SQL).toContain("raise exception 'STALE_CLAIM: % (generation %, held now at %)'")
  expect(SQL).toContain('create or replace trigger mdg_write_fence before insert or update or delete on catalogue.course_intakes')
  expect(SQL).toContain('create or replace trigger mdg_write_fence before insert or update or delete on catalogue.course_fees')
  expect(SQL).toContain("v_fence := security.mdg_fence_claim_many_v1(v_ids, 'intakes', 'run_now:' || v_id::text);")
  expect(SQL).toContain("'7376b793ba9b55db4f5c8b077c95c25e'")
  expect(SQL).toContain("raise exception 's1538: fence self-test failed (skipped %, holder wrote %)'")
})

test('re-queue: after a rule change only; holds, locks, Layer 4 and start rules are never re-queued; paid only inside the spend check', () => {
  expect(SQL).toContain("a re-queue follows a reader or rule change: give since (when it changed) and change_ref (the release)")
  for (const w of ["then 'hard_hold'", "then 'manual_lock'", "then 'l4_pending'", "then 'awaiting_start_rule'", "then 'planned_after_change'"]) expect(SQL).toContain(w)
  expect(SQL).toContain("when v_actual + v_reserved + coalesce(p_proposed_usd, 0) > v_cap then 'actual + reserved + proposed would pass budgets.ai_daily_ceiling_usd'")
  expect(SQL).toContain("v_ref text := security.ai_use_refusal_v1(p_service);")
  expect(SQL).toContain("if not coalesce((v_spend->>'ok')::boolean, false) then")
  expect(SQL).toContain("only ai_failed groups are re-queued (deterministic fee reads are read again when the reader or the page changes)")
  expect(SQL).not.toMatch(/parked_ai|ai_ready/)
})

test('retirement wave 1: two folds, immediate cutover, no new cron job, nothing dropped or deleted', () => {
  expect(SQL).toContain("values ('fee-reader', 'worker_lane', 'fee-reader', 'select security.fee_reader_tick_v1() where security.quiet_hours_open_v1(''fee-reader'')',")
  expect(SQL).toContain("('fid-det-sweep', 'worker_lane', 'fid-det-sweep', 'select security.fid_det_tick_v1()'")
  expect(SQL).toContain("perform cron.alter_job(j.jobid, active := false);")
  expect(SQL).not.toMatch(/cron\.schedule\s*\(/)
  expect(SQL).not.toMatch(/^\s*(drop|delete|truncate)\b/im)
  expect(SQL).toContain("where kind = 'function' and name = 'public.svc_calendar_reread_record' and status = 'retiring';")
})

test('housekeeping', () => {
  expect(SQL).toMatch(/^-- Replaces: security\.job_run_now_v1/m)
  expect(SQL).toMatch(/^-- Retires: the calendar-reread cron row/m)
  for (const t of ['pipeline.mdg_fence_events', 'pipeline.enrich_requeue_events']) expect(SQL).toContain(`comment on table ${t}`)
})
