// Guards: CF-247 Admit now, the on-demand admission tool (COORD-S1 UI-11 to UI-18, release 69 §2, §3 and §7; Platform Admin 20 Dec 2026 13:19 to 15:14;
// MANDATE-ONDEMAND-V743): Admit now writes links, fees and
// intakes for whole universities, "all" or chosen courses through the existing writers only, chunked on the server, with no reason anywhere; the
// fees and intakes are admitted from a fresh stored-only read (the on-demand run) through the governed writers (UI-16), intakes replace a different
// date of the same intake (release 69 §3); every replacement keeps the old value in its receipt; the three callers (button, the
// on-demand API action admit_now with a lane key) share one request shape; it is a permanent on-demand tool, registered active (the earlier
// temporary name is never used), and no operations route names GitHub; Rule 0.
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217191500_cf247_throwaway_basic_admit_now.sql', 'utf8')
const DBT = fs.readFileSync('supabase/tests/admit_now.sql', 'utf8')
const PERM = fs.readFileSync('supabase/migrations/20261217191700_cf247_admit_now_permanent.sql', 'utf8')
const FN_ONDEMAND = fs.readFileSync('supabase/functions/ondemand-run/index.ts', 'utf8')
const FN = fs.readFileSync('supabase/functions/ondemand-run/index.ts', 'utf8')
const UI = fs.readFileSync('src/AdmitNow.jsx', 'utf8')
const MAIN = fs.readFileSync('src/mature-main.jsx', 'utf8')
const UNIS = fs.readFileSync('src/AdaptersWorkspace.jsx', 'utf8')
const RUN = fs.readFileSync('src/RunNow.jsx', 'utf8')
const code = MIG.replace(/^\s*--.*$/gm, '')

test('housekeeping (first migration): replaces and retires lines, a comment on each new table, the job catalogued, settings with range and unit', () => {
  expect(MIG).toMatch(/^-- Replaces: .+$/m)
  expect(MIG).toMatch(/^-- Retires: nothing$/m)
  for (const t of ['admit_now_requests', 'admit_now_units', 'admit_now_request_units']) expect(code).toContain(`comment on table pipeline.${t} is`)
  expect(code).toContain("insert into pipeline.rollup_targets (target_code, legacy_job, call_sql, call_md5, schedule, rollup_group, priority, enabled, mode, expected_ms, max_age, note)")
  expect(code).toContain("values ('admit-now', null, 'select security.admit_now_tick_v1()', md5('select security.admit_now_tick_v1()'), '* * * * *', 'B'")
  expect(code).toContain("insert into pipeline.automation_catalogue (jobname, area, sort, label, description, control_rank, batch_editable, layer23_stage)")
  expect(code).toContain("('pipeline', 'admit_now.batch_courses', 'Admit now: courses a chunk',")
  expect(code).toContain("security.pipeline_num_v1('admit_now.batch_courses', 200)")
  expect(code).toContain("security.pipeline_num_v1('admit_now.tick_seconds', 40)")
  expect(code).toContain("('pipeline', 'admit_now.read_check_seconds',")
  expect(code).not.toMatch(/\bdrop\s+(table|function|index)\b|\bdelete\s+from\b|\btruncate\b/i)
})

test('only the existing writers and routes write: the fresh read is the on-demand run; the intake dates writer unchanged; the API edit md5-checked', () => {
  expect(code).toContain("v := public.admin_ondemand_run_v1(jsonb_build_object('provider_ids', jsonb_build_array(u.provider_id)), array['read', 'admit', 'validate', 'publish'], 'run');")
  expect(code).toContain('v_fields := case when v_run is not null then security.ondemand_run_fields_v1(v_run, q.preview->\'route\') end;')
  expect(code).toContain('v_res := security.intake_dates_apply_v1(null, p_courses);')
  expect(code).not.toMatch(/create or replace function security\.(bulk_admit_v1|intake_dates_apply_v1|native_fee_admit_v1|admin_ondemand_run_v1|reader_job_admit_\w+)\b/)
  expect(code).not.toContain('bulk_admit_v1(')
  expect(code).toContain("if md5(v_def) <> 'd49d8cfc581bf55ba3fbbfae3ad2ffbf' then")
  expect(code).toContain("must occur exactly once")
})

test('fresh read first (UI-16): the run is started as the request actor, the unit waits for it, and its per-field result gives read, filled and replaced', () => {
  expect(code).toContain("perform set_config('request.jwt.claims', jsonb_build_object('sub', u.actor, 'role', 'authenticated')::text, true);")
  expect(code).toContain("return jsonb_build_object('state', 'waiting', 'detail', jsonb_build_object('read_request', v->>'request'")
  expect(code).toContain("security.pipeline_num_v1('admit_now.read_check_seconds', 60)")
  expect(code).toContain("'filled', case when f = 'fees' then coalesce((o->>'first_fill')::int, 0) else 0 end")
  expect(code).toContain("'replaced', case when f = 'fees' then coalesce((o->>'refreshed')::int, 0) else 0 end")
  expect(code).toContain("select p from unnest(array['links', 'read', 'intakes'])")
})

test('intakes (release 69 §3): the same intake (course, label, year, campus) with a different date is replaced, an empty one filled, the old row kept', () => {
  expect(code).toContain("and lower(btrim(o.intake_label)) = lower(btrim(n.intake_label)) and o.intake_year is not distinct from n.intake_year")
  expect(code).toContain("and o.campus_id is not distinct from n.campus_id and o.start_date is distinct from n.start_date;")
  expect(code).toContain("update catalogue.course_intakes o set status = 'inactive'")
  expect(code).toContain("m.field in ('intakes', 'all')) then\n          v := security.admit_now_hold_v1(v, 'MANUAL_LOCK'); continue;")
  expect(code).toContain("'admit_now_intake_' || case when v_dated > 0 then 'replace' else 'fill' end")
  expect(code).toContain("'before', coalesce(v_old, '[]'::jsonb),")
  expect(code).not.toMatch(/delete\s+from\s+catalogue\.course_intakes/i)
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

test('one request shape for three callers, no reason; chunks in subtransactions; all-failed ends failed', () => {
  expect(code).toContain('create or replace function public.admin_basic_admit_now_v1(p_request jsonb)')
  expect(code).toContain('create or replace function public.svc_basic_admit_now_v1(p_lane text, p_request jsonb)')
  expect(code).toContain("raise exception 'INVALID_INPUT: give exactly one of universities or courses'")
  expect(code).toContain("if auth.uid() is null or v_rank < 4 then")
  expect(code).not.toMatch(/p_reason/)
  expect(code).toContain("then 'failed' else 'done' end")
  expect(code).toContain("'chunk_failed', true")
  expect(code).toContain("if p_action = ''admit_now'' then")
  expect(FN).toContain('const ACTIONS = ["run", "preview", "status", "admit_now", "golden_recheck"];')
  expect(FN).toContain('pick(["universities", "courses", "fields"])')
})

test('the UniAdmit key is issued to Vault through the s2080 issuer, or held until the key platform paste file has run', () => {
  expect(code).toContain("v := security.ondemand_api_key_issue_v1('uniadmit', v_actor);")
  expect(code).toContain('HELD until admin docs/paste/PASTE-S2080-ONDEMAND-KEY-PLATFORM.sql has run')
  expect(code).not.toMatch(/decrypted_secret/)
})

test('the Admit now button sits beside Run now on Data delivery, and in the one-university panel of each Universities row, with no reason box', () => {
  expect(MAIN).toContain('<RunNowCard rank={rank} onError={err}/><AdmitNowCard rank={rank} onError={err}/>')
  // s2399 UI-University-OnDemand (Platform Admin PA-2027-01-02-2216): on a Universities row both are steps of the one-university panel
  expect(UNIS).toContain('<UniversityOnDemandButton rank={rank} providerId={pid} name={row.name} open={onDemand}')
  expect(UNIS).not.toMatch(/RunNowRow|AdmitNowRow/)
  expect(UI).toContain("call('admin_basic_admit_now_v1',{p_request:")
  expect(UI).toContain("call('admit_now_status_v1',{p_request:")
  expect(UI).not.toMatch(/reason['"]?\s*:/i)
  expect(UI).toContain("if(scope==='all')return{universities:'all',...base}")
  expect(UI).toContain("if(scope==='courses')return{courses:parseList(codes),...base}")
})

test('the rolled-back proof admits a whole university in chunks and two courses through the API action', () => {
  expect(DBT).toContain("security.ondemand_api_v1('ondemand-v1-fixture_lane', 'admit_now'")
  expect(DBT).toContain("raise exception '(4) a replacement without its old link")
  expect(DBT).toContain("raise exception '(2) the fresh read was not queued")
  expect(DBT).toContain("raise exception '(5) the planted replacement was not made with its old date in the receipt'")
  expect(DBT).toContain("raise exception 'CF-DBTEST-PASSED Admit now")
  expect(DBT).not.toMatch(/'[0-9a-f]{8}-[0-9a-f]{4}-/)
})

test('Run now screen fixes (release 69 §7): empty choice never the whole workflow, can_run respected, names as text, stale previews dropped, full receipt ids', () => {
  expect(RUN).toContain('if(Array.isArray(steps)&&steps.length===0)return false')
  expect(RUN).toContain("p_steps:chosen,p_mode:'run'")
  expect(RUN).not.toMatch(/chosen&&chosen\.length\?chosen:null/)
  expect(RUN).toContain("preview?.can_run!==false")
  expect(RUN).toContain('export function uniName(names,id,given)')
  expect(RUN).not.toMatch(/names\[[a-z.]+provider_id\]\|\|/)
  expect(RUN).toContain('const mine=++token.current')
  expect(RUN).toContain('<code data-run-now-receipt={id}>{id}</code>')
  expect(RUN).not.toMatch(/id\.slice\(0,8\)/)
})

test('Admit now is permanent (Platform Admin 20 Dec 15:03): kept at the cutover; its code, notes and screens never use the earlier temporary name', () => {
  const perm = PERM.replace(/^\s*--.*$/gm, '')
  expect(PERM).toMatch(/^-- Replaces: .+$/m)
  expect(PERM).toMatch(/^-- Retires: nothing$/m)
  expect(perm).toContain("raise exception 'Admit now naming: % would change outside its comments and receipt wording', f;")
  expect(PERM).not.toMatch(/throwaway/i)
  for (const src of [UI, MAIN, UNIS, FN_ONDEMAND, PERM]) expect(src).not.toMatch(/throwaway|retires at the UNTETHER/i)
})

test('no GitHub in operations (Platform Admin 20 Dec 15:14; UI-17): the Admit now screen, its API action and its notes name only the Admin button and the API', () => {
  for (const src of [UI, FN_ONDEMAND]) expect(src).not.toMatch(/github|request file/i)
  // the comments and catalogue text the migration writes (its read-back only searches for the word)
  for (const line of PERM.split('\n').filter((l) => /comment on (table|function)|description = |set note = /.test(l))) expect(line).not.toMatch(/github/i)
})
