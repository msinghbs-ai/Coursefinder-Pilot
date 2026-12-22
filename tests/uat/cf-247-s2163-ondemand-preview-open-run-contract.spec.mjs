// Guards: COORD-S1 release 122 §7 (22 Dec 2026; preview wording) and S3-Build QA HOLD #2480 (22 Dec 2026 04:20:52, first item): the on-demand
// preview names what the start does with the university's open run (join the same-steps on-demand run, refuse, or stop it through the governed
// stop and start a run), never "joins the open run" for a run the start would stop; an overdue planned run is ended with its reason and the
// Admit now read it blocked reaches its admission and settles (rolled-back proof).
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217201100_cf247_s2163_ondemand_preview_open_run_action.sql', 'utf8')
const code = MIG.replace(/^\s*--.*$/gm, '')
const DBT = fs.readFileSync('supabase/tests/s2163_stale_planned_run_admit_now.sql', 'utf8')
const UI = fs.readFileSync('src/RunNow.jsx', 'utf8')

test('replaced only from the read definition', () => {
  expect(code).toContain("where oid = 'security.ondemand_preview_v1(uuid[],text[])'::regprocedure)")
  expect(code).toContain("is distinct from '41a52323504a6d1882cd4e6785c2d0cd' then")
})

test('the open run is read as the start reads it, and the action follows s2102 and s2103', () => {
  expect(code).toContain("and r.state not in ('done', 'failed', 'refused') and r.ended_at is null")
  expect(code).toContain("order by coalesce(r.template_key is not null and jsonb_typeof(r.stage_state -> 'ondemand') = 'object', false) desc, r.started_at desc limit 1) orun")
  expect(code).toContain("when u1.od and ((u1.od_steps is null and v_all) or (u1.od_steps is not null and not v_all and u1.od_steps @> v_stage and u1.od_steps <@ v_stage))")
  for (const a of ["'starts a run'", "'joins the open run'", "'refused: the open on-demand run runs other steps'",
    "'refused: the open run has an admission cycle still running'", "'stops the open run and starts a run'"]) expect(code).toContain(a)
  expect(code).toContain("and y.state not in ('ended', 'held')) cycle_running")
  expect(code).toContain("'joins', (select count(*) from jsonb_array_elements(v_unis) x where x->>'action' = 'joins the open run')")
  expect(code).not.toMatch(/case when u\.open_run is not null then 'joins the open run'/)
})

test('the screen does not say the run joins an open run it may stop', () => {
  expect(UI).not.toContain('joins the open run at')
  expect(UI).toContain('(the open run: ${u.open_run.stage?stepLabel(u.open_run.stage)')
})

test('no catalogue value, nothing dropped or deleted, no consumer API, no temporary table, Decision 260 lines', () => {
  expect(code).not.toMatch(/unsw|melbourne\.edu|https?:\/\//i)
  expect(code).not.toMatch(/^\s*(drop|delete|truncate)\b/im)
  expect(code).not.toMatch(/website_v2|zoho_edge|website_edge|website_api_v2|svc_website_settings_v1/i)
  expect(code).not.toMatch(/temporary table|create temp /i)
  expect(MIG).toMatch(/^-- Replaces: .+$/m)
  expect(MIG).toMatch(/^-- Retires: nothing$/m)
})

test('the rolled-back proof plants the overdue planned run and drives the real controller and Admit now target', () => {
  for (const k of ["'(1) the overdue planned run is not named for the governed stop: % %'", "'(1) the open on-demand run of the same steps is not joined: % %'",
    "'(1) an ended run is read as open: % %'", "'(1) an open on-demand run of other steps is not named refused: %'",
    "'(2) the fresh read was not queued: % % %'", "v := security.workflow_dispatch_tick_v1();",
    "'(3) the overdue planned run was not ended with its reason: % % %'", "'(3) no single run_stopped receipt binds the overdue run to the new run'",
    "'(3) the request joined the overdue run or did not start its own: % %'", "'(4) the unit did not reach its admission and settle: request % unit % % counts % detail %'",
    "raise exception 'CF-DBTEST-PASSED s2163"]) expect(DBT).toContain(k)
  expect(DBT.replace(/^\s*--.*$/gm, '')).not.toMatch(/temporary table|create temp /i)
})
