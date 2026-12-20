// Guards: CF-247 Throwaway-BasicAdmitNow (COORD-S1 UI-11 to UI-15; Platform Admin 20 Dec 2026 13:19 to 13:33): Admit now writes links, fees and
// intakes for whole universities, "all" or chosen courses through the existing writers only, chunked on the server, with no reason anywhere; the
// overwrite rule is its own (bulk_admit_v1 is unchanged); every replacement keeps the old value in its receipt; the three callers (button, the
// on-demand API action admit_now with a lane key, the GitHub request file) share one request shape; everything is registered retiring; Rule 0.
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217191500_cf247_throwaway_basic_admit_now.sql', 'utf8')
const DBT = fs.readFileSync('supabase/tests/throwaway_basic_admit_now.sql', 'utf8')
const FN = fs.readFileSync('supabase/functions/ondemand-run/index.ts', 'utf8')
const UI = fs.readFileSync('src/AdmitNow.jsx', 'utf8')
const MAIN = fs.readFileSync('src/mature-main.jsx', 'utf8')
const UNIS = fs.readFileSync('src/AdaptersWorkspace.jsx', 'utf8')
const code = MIG.replace(/^\s*--.*$/gm, '')

test('housekeeping: replaces and retires lines, a comment on each new table, the job catalogued, settings with range and unit, all retiring', () => {
  expect(MIG).toMatch(/^-- Replaces: .+$/m)
  expect(MIG).toMatch(/^-- Retires: nothing$/m)
  for (const t of ['admit_now_requests', 'admit_now_units', 'admit_now_request_units']) expect(code).toContain(`comment on table pipeline.${t} is`)
  expect(code).toContain("insert into pipeline.rollup_targets (target_code, legacy_job, call_sql, call_md5, schedule, rollup_group, priority, enabled, mode, expected_ms, max_age, note)")
  expect(code).toContain("values ('admit-now', null, 'select security.admit_now_tick_v1()', md5('select security.admit_now_tick_v1()'), '* * * * *', 'B'")
  expect(code).toContain("insert into pipeline.automation_catalogue (jobname, area, sort, label, description, control_rank, batch_editable, layer23_stage)")
  expect(code).toContain("('pipeline', 'admit_now.batch_courses', 'Admit now: courses a chunk',")
  expect(code).toContain("security.pipeline_num_v1('admit_now.batch_courses', 200)")
  expect(code).toContain("security.pipeline_num_v1('admit_now.tick_seconds', 40)")
  expect(code).toContain("'retiring', '{}'::text[], 'UNTETHER-01 cutover (the on-demand run)', 'Throwaway-BasicAdmitNow'")
  expect(code).not.toMatch(/\bdrop\s+(table|function|index)\b|\bdelete\s+from\b|\btruncate\b/i)
})

test('only the existing writers write; bulk_admit_v1 and the intake writer are called unchanged; the on-demand API is edited md5-checked', () => {
  expect(code).toContain("v_res := security.bulk_admit_v1(v_rows, 'admit_now');")
  expect(code).toContain('v_fee := security.native_fee_admit_v1(v_reqs, v_fence, v_key);')
  expect(code).toContain('v_res := security.intake_dates_apply_v1(null, p_courses);')
  expect(code).not.toMatch(/create or replace function security\.(bulk_admit_v1|intake_dates_apply_v1|native_fee_admit_v1)\b/)
  expect(code).toContain("if md5(v_def) <> 'd49d8cfc581bf55ba3fbbfae3ad2ffbf' then")
  expect(code).toContain("must occur exactly once")
})

test('links: the bound page by CRICOS code or exact title with stored evidence, no lock, no pending Layer 4 review, never a held page; old link kept', () => {
  expect(code).toContain("when r.ib is null or r.ib not in ('cricos_code', 'exact_title') then 'IDENTITY_NOT_CRICOS_OR_EXACT_TITLE'")
  expect(code).toContain("when r.ev is null then 'NO_STORED_EVIDENCE'")
  expect(code).toContain("m.field in ('course_url', 'official_url', 'all')) then 'MANUAL_LOCK'")
  expect(code).toContain("then 'LAYER4_PENDING'")
  expect(code).toContain("security.course_link_hold_basis_v1(r.course_id, 'official_course', v_url, v_src) is not null then v_why := 'LINK_REPLACED_REJECTED_OR_HELD'")
  expect(code).toContain("'before', v_before,")
  expect(code).toContain("'ADMIT_NOW_LINK_KEPT_BY_GUARD'")
  expect(code).toContain("insert into search.refresh_requests (requested_by) values ('admit now links: '")
})

test('fees: only a row held for a different value alone is replaced, on the same fee basis; the receipt keeps the old value', () => {
  expect(code).toContain(`elsif x->'reasons' = '["BULK_DIFFERENT_VALUE"]'::jsonb then null;`)
  expect(code).toContain("br.reasons = array['BULK_DIFFERENT_VALUE']")
  expect(code).toContain("then\n      v := security.admit_now_hold_v1(v, 'REPLACE_BASIS_DIFFERS'); continue;")
  expect(code).toContain("'admit_now_fee_replace'")
  expect(code).toContain("'before', o->'before', 'after', o->'value'")
})

test('one request shape for three callers, no reason; chunks in subtransactions; all-failed ends failed', () => {
  expect(code).toContain('create or replace function public.admin_basic_admit_now_v1(p_request jsonb)')
  expect(code).toContain('create or replace function public.svc_basic_admit_now_v1(p_lane text, p_request jsonb)')
  expect(code).toContain("raise exception 'INVALID_INPUT: give exactly one of universities or courses'")
  expect(code).toContain("if auth.uid() is null or v_rank < 4 then")
  expect(code).not.toMatch(/p_reason/)
  expect(code).toContain("then 'failed' else 'done' end")
  expect(code).toContain("'chunk_failed', true")
  expect(code).toContain("if p_action = ''admit_now'' then")
  expect(FN).toContain('const ACTIONS = ["run", "preview", "status", "admit_now"];')
  expect(FN).toContain('pick(["universities", "courses", "fields"])')
})

test('the UniAdmit key is issued to Vault through the s2080 issuer, or held until the key platform paste file has run', () => {
  expect(code).toContain("v := security.ondemand_api_key_issue_v1('uniadmit', v_actor);")
  expect(code).toContain('HELD until admin docs/paste/PASTE-S2080-ONDEMAND-KEY-PLATFORM.sql has run')
  expect(code).not.toMatch(/decrypted_secret/)
})

test('the Admit now button sits beside Run now on Data delivery and on each Universities row, with no reason box', () => {
  expect(MAIN).toContain('<RunNowCard rank={rank} onError={err}/><AdmitNowCard rank={rank} onError={err}/>')
  expect(UNIS).toContain('<AdmitNowRowButton rank={rank} providerId={pid} name={row.name} open={admitNow}')
  expect(UI).toContain("call('admin_basic_admit_now_v1',{p_request:")
  expect(UI).toContain("call('admit_now_status_v1',{p_request:")
  expect(UI).not.toMatch(/reason['"]?\s*:/i)
  expect(UI).toContain("if(scope==='all')return{universities:'all',...base}")
  expect(UI).toContain("if(scope==='courses')return{courses:parseList(codes),...base}")
})

test('the rolled-back proof admits a whole university in chunks and two courses through the API action', () => {
  expect(DBT).toContain("raise exception '(2) A was not chunked")
  expect(DBT).toContain("security.ondemand_api_v1('ondemand-v1-fixture_lane', 'admit_now'")
  expect(DBT).toContain("raise exception '(4) a replacement without its old link")
  expect(DBT).toContain("raise exception '(5) a fee replacement without its old value")
  expect(DBT).toContain("raise exception 'CF-DBTEST-PASSED Throwaway-BasicAdmitNow")
  expect(DBT).not.toMatch(/'[0-9a-f]{8}-[0-9a-f]{4}-/)
})
