// Guards: CF-247 s2081 on-demand corrections inside UI-OnDemandRunNow and Engine-RunFailsOnAllMissingReceipts (release 72 async start and 93 §2
// governed stop, s2103: joins are decided by the dispatcher's start; SS-Programme-Control 20 Dec 2026 12:16 P0
// join scope; 13:16 #3986 per-field receipt integrity; COORD-S1 release 64 §2): a join keeps the open run's exact steps or is refused unchanged;
// per-field receipts are the cycle's written rows for courses revised in that cycle; job ids apart; failed items field-scoped; shared jobs once;
// unknown hold counts null; settle counts D74 rows of the request's own runs only; guarded edits; Rule 0.
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217191200_cf247_s2081_ondemand_scope_and_receipts.sql', 'utf8')
const DBT = fs.readFileSync('supabase/tests/s2081_ondemand_scope_and_receipts.sql', 'utf8')
const code = MIG.replace(/^\s*--.*$/gm, '')

test('the live bodies are edited where they were read', () => {
  expect(MIG).toContain("pg_temp.cf_edit_def('public.admin_ondemand_run_v1(jsonb,text[],text)'::regprocedure, 'efd5295bdb076f96b4c0db7cde4c4eb5'")
  expect(MIG).toContain("pg_temp.cf_edit_def('security.ondemand_settle_v1(uuid)'::regprocedure, 'e865d659dc2c1a61ad4f19da681c8434'")
  expect(MIG).toContain("pg_temp.cf_edit_def('public.admin_ondemand_requests_v1(uuid)'::regprocedure, '2095948de5c934366fc7aace30a03abc'")
  expect(MIG).toMatch(/^-- Replaces: .+$/m)
  expect(MIG).toMatch(/^-- Retires: nothing$/m)
})

test('a join keeps the exact steps or is refused without a change', () => {
  expect(code).toContain("raise exception 'INCOMPATIBLE_OPEN_RUN: the open run of this university is not an on-demand run (run %)', v_open.id;")
  expect(code).toContain('if not ((v_open_steps is null and v_all) or (v_open_steps is not null and not v_all and v_open_steps @> v_stage_steps and v_open_steps <@ v_stage_steps)) then')
  expect(code).toContain("set stage_state = jsonb_set(u.stage_state, '{ondemand,joined_requests}',")
  // the old join text appears only as the guarded edit's search fragment, never in a replacement
  expect(code.split("jsonb_build_object('ondemand', jsonb_build_object('request', v_req, 'override', true, 'joined', true))").length - 1).toBe(1)
})

test('receipts are written rows bound to the cycle; counts never come from reports alone', () => {
  expect(code).toContain("jsonb_build_object('receipt_id', f || ':' || a.row_id, 'course_id', a.course_id)")
  expect(code).toContain('from pipeline.mdg_cycle_admitted_rows_v1 a')
  expect(code).toContain("rr.scope_key = f and rr.requested_at >= y.started_at")
  expect(code).toContain("o := o || jsonb_build_object('admitted', v_rc.n_all, 'first_fill', v_rc.n_first, 'refreshed', v_rc.n_all - v_rc.n_first);")
  expect(code).toContain("c.key <> 'admitted'")
  expect(code).toContain('if v_ok > 0 then')
  expect(code).toContain("where y.job_domains->>(x #>> '{}') = f);")
  expect(code).toContain("'held_by_reason', jsonb_build_object(h->>'hold', null)")
  expect(code).toContain('create or replace function security.ondemand_run_shared_read_v1(p_run uuid)')
  expect(code).toContain("where b.job_id::text in (select jsonb_array_elements_text(cy.jobs) from pipeline.university_runs ru join pipeline.mdg_cycles cy")
})

test('the rolled-back proof covers joins, contradictory reports, shared and unrelated jobs, and failed reads to a failed run', () => {
  for (const s of ["'(A1) narrower steps joined: %'", "'(A2) a whole-workflow run was joined at rank 4: %'", "'(A3) a scheduled run was joined: %'",
    "'(A4) the joined run lost its scope: %'", "'(A4) the same steps were not joined: %'", "'(A3) the scheduled run was not stopped through the governed stop'", "'(B2) the contradictory fees report produced counts: %'", "'(B3) the shared job appears inside a field'",
    "'(B5) the unrelated cycle leaked in'", "'(C1) the run did not end failed on a failed read: state %, closed %'", "'(C2) cohort keys with no job were not held'",
    "'(C3) a partial callback was not held incomplete'", "'CF-DBTEST-PASSED s2081"]) expect(DBT).toContain(s)
  expect(DBT).toContain('perform security.workflow_advance_v1(v_run);')
  expect(DBT).toContain("v := security.ondemand_start_one_v1((v->>'request')::uuid, v_pid);")
  expect(DBT).not.toMatch(/'[0-9a-f]{8}-[0-9a-f]{4}-/)
  expect(code).not.toMatch(/https?:\/\//)
})
