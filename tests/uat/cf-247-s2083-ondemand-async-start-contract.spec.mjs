// Guards: CF-247 s2083 on-demand request starts each university asynchronously (Engine-OnDemandRunAPI defect fix; COORD-S1 releases 72 and 74;
// release 72 async start and 93 §2 governed stop, s2103): the request
// is recorded and answered at once with pending starts; the existing workflow dispatcher starts or joins each university in its own subtransaction;
// a request with a start pending is not settled; the GitHub request route is registered as a retiring throwaway; guarded edits; Rule 0.
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217191400_cf247_s2083_ondemand_async_start.sql', 'utf8')
const DBT = fs.readFileSync('supabase/tests/s2083_ondemand_async_start.sql', 'utf8')
const code = MIG.replace(/^\s*--.*$/gm, '')

test('the live bodies are edited where they were read', () => {
  expect(MIG).toContain("pg_temp.cf_edit_between('public.admin_ondemand_run_v1(jsonb,text[],text)'::regprocedure, '96c2681c65ca845b23df89e292b415f8',")
  expect(MIG).toContain("pg_temp.cf_edit_def('security.workflow_dispatch_tick_v1()'::regprocedure, '988ef252246db650826ced09e64569ab',")
  expect(MIG).toContain("pg_temp.cf_edit_def('security.ondemand_settle_v1(uuid)'::regprocedure, '41d8ecdd0f2af382b397d936b819b4ae',")
  expect(MIG).toMatch(/^-- Replaces: .+$/m)
  expect(code).toContain("comment on table pipeline.ondemand_request_starts is '")
})

test('the request records pending starts and returns; the dispatcher starts one per subtransaction; settle waits', () => {
  expect(code).toContain('insert into pipeline.ondemand_request_starts (request_id, provider_id) select v_req, x from unnest(v_providers) x on conflict do nothing;')
  expect(code).toContain("for r in select s.request_id, s.provider_id from pipeline.ondemand_request_starts s where s.state = 'pending' order by s.queued_at, s.request_id, s.provider_id loop")
  expect(code).toContain('v_out := v_out || security.ondemand_start_one_v1(r.request_id, r.provider_id);')
  expect(code).toContain("and not exists (select 1 from pipeline.ondemand_request_starts s where s.request_id = r.id and s.state = 'pending')")
  expect(code).toContain("raise exception 'INCOMPATIBLE_OPEN_RUN: the open run of this university runs other steps (run %, steps %)'")
  expect(code).toContain("for update skip locked;")
})

test('the GitHub request route is a retiring throwaway, replaced by the on-demand API', () => {
  expect(code).toContain("'ondemand-run API (Engine-OnDemandRunAPI)', 'Throwaway-GitHubRequestRoute',")
})

test('the rolled-back proof runs a 10-university request: 10 starts after a verified stop, then 9 joins and 1 refusal', () => {
  for (const s of ["'(1) the request took % ms'", "'(2) settled with starts pending'", "'(3) the automatic run was not stopped through the governed stop'",
    "'(3) the request does not list 10 runs and no refusal'", "'(4) the busy university was not refused'", "'(4) the request does not list 9 joins and 1 refusal'",
    "'CF-DBTEST-PASSED s2083"]) expect(DBT).toContain(s)
  expect(DBT).not.toMatch(/'[0-9a-f]{8}-[0-9a-f]{4}-/)
})
