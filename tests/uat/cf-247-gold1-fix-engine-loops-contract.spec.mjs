// Guards: gold1-fix engine (Platform Admin approval by name 9 Dec 2026 about 22:00 AEDT, in chat: "gold1-fix engine: stop loops and silent stalls"): the D74 candidate scans stop at n and a tick that runs out of time with work left is recorded and alerted; a D74 job is judged once per set of inputs; only the university's own pages reach its D74 batch; stuck brain items reach COORD; superseded stalls close; the page re-find checks the active link and is fast; a D74 refusal from another page is not used; the calendar recorder picks the capture that prints the quotes and accepts own-page-linked documents; a held plan stage is a stall
// supabase/migrations/20261214080000 to 20261214080400 (cf247_gold1_*). Generic engine work: these files hold no university, host, course, amount or year.
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const dir = 'supabase/migrations'
const read = (f) => fs.readFileSync(`${dir}/${f}`, 'utf8')
const M1 = read('20261214080000_cf247_gold1_d74_fast_candidates_judge_once.sql')
const M2 = read('20261214080100_cf247_gold1_d74_own_site_pages.sql')
const M3 = read('20261214080200_cf247_gold1_brain_exceptions_surface_superseded.sql')
const M4 = read('20261214080300_cf247_gold1_page_refind_stale_refusals.sql')
const M5 = read('20261214080400_cf247_gold1_calendar_recorder_held_class.sql')
const ALL = [M1, M2, M3, M4, M5]

test('every gold1-fix migration checks the live bodies it replaces first, and finds each edit point exactly once', () => {
  expect(M1).toContain("'3c97e9a8da1b642e1c8890d8f0147e95'")   // d74_intake_candidates_v1
  expect(M1).toContain("'5d44bcc620549ec8f5dfb462966b5984'")   // d74_field_candidates_v1
  expect(M1).toContain("'a6163047e618864c87bfecee208e12b5'")   // d74_intakes_tick_v1
  expect(M1).toContain("'5acc1d029eda06d0672cee67172fbc36'")   // d74_fields_tick_v1
  expect(M2).toContain("'b73cf7008aae64e1c440308a450b58b5'")   // d74_course_pages_v1
  expect(M3).toContain("'a606cab747690ca58a1e3853dd39caea'")   // brain_tick_v1
  expect(M3).toContain("'c5fa6e60a4ab5b981c74ebcbe3a30eb6'")   // brain_dispatch_progress_v1
  expect(M4).toContain("'c539a5954ed0b76e0294ab849f4c5a44'")   // course_page_refind_v1
  expect(M4).toContain("'2d9e81f964f483cc49fa99f18c440168'")   // gap_decide_v1
  expect(M5).toContain("'bfe365ecb4f6e18d89de1d5d510797f0'")   // calendar_decision_record_v1
  expect(M5).toContain("'e25eb3a023d751e322c57c0a69335f13'")   // workflow_close_held_v1
  expect(M5).toContain("'14b6d8b93474e3e72e466e68e5bc9543'")   // workflow_park_refusal_v1
  for (const m of [M2, M3, M4, M5]) expect(m).toMatch(/is not found exactly once/)
})

test('item 1: the candidate scans read the jobs once, list universities in priority order, and stop at n', () => {
  for (const fn of ['d74_intake_candidates_v1', 'd74_field_candidates_v1']) {
    const body = M1.slice(M1.indexOf(`create or replace function security.${fn}`), M1.indexOf('end $fn$;', M1.indexOf(`create or replace function security.${fn}`)))
    expect(body).toContain('language plpgsql stable')
    expect(body).toContain('into v_pids, v_jobs, v_fins')                 // one pass over the look-back
    expect(body).toContain('from unnest(v_pids, v_jobs, v_fins) u(pid, jid, fin)')
    expect(body).toContain('offset 0) cand')                               // the order is set before the costly tests
    expect(body).toContain('limit 1;')
    expect(body).toContain('exit when v_found >= v_limit;')
    expect(body).toContain("security.pipeline_num_v1('d74.intake_lookback_days', 7)")
    expect(body).not.toMatch(/order by \d+ is null/)                       // no positional expression in an ORDER BY
  }
  expect(M1).toContain("coalesce(security.d74_active_mapping_v1(uni.pid, 'intakes')->'calendar'->>'default_intakes', '') = 'true'")  // once per university
})

test('item 1 (Rule 0 item 7): the countries D74 judges are the list setting d74.countries; no country code is written in the scans', () => {
  expect(M1).toContain("values ('pipeline','d74.countries',")
  expect(M1).toContain("'list',(select coalesce(jsonb_agg(c.iso_alpha2 order by c.iso_alpha2),'[]'::jsonb) from ref.countries c")
  expect(M1).toContain("raise exception 'gold1-fix: setting d74.countries is empty; D74 would judge no university'")
  expect(M1.match(/v_countries text\[\] := array\(select jsonb_array_elements_text\(coalesce\(security\.toolset_setting\('pipeline', 'd74\.countries'\), '\[\]'::jsonb\)\)\);/g)).toHaveLength(2)
  expect(M1.match(/iso_alpha2 = any \(v_countries\)/g)).toHaveLength(2)
  for (const m of ALL) expect(m.replace(/^\s*--.*$/gm, '')).not.toMatch(/iso_alpha2\s*(?:=|in)\s*\(?'[A-Z]{2}'/)
})

test('item 1: a tick that finds work but batches nothing because its time ran out is recorded, alerted and not a plain result', () => {
  for (const tick of ['d74-verified-intakes', 'd74-verified-fees-english']) expect(M1).toContain(`perform security.d74_tick_stall_v1('${tick}'`)
  expect(M1.match(/if clock_timestamp\(\)>=cutoff then timed_out:=true; exit; end if;/g)).toHaveLength(2)
  expect(M1.match(/return jsonb_build_object\('status','timed_out'/g)).toHaveLength(2)
  expect(M1).toContain('create table if not exists pipeline.d74_tick_stalls')
  expect(M1).toContain("'d74-tick-timeout:' || p_tick || ':' || to_char(date_trunc('hour', now(), 'UTC'), 'YYYYMMDDHH24')")
  expect(M1.match(/interval '15 seconds'; -- fixed: dispatcher time-out safety margin/g)).toHaveLength(2)
})

test('item 2: a job finished or held with the same inputs is not judged again; changed inputs or a pending re-check judge it again', () => {
  expect(M1).toContain('create table if not exists pipeline.d74_job_judgements')
  const key = M1.slice(M1.indexOf('create or replace function security.d74_job_inputs_key_v1'), M1.indexOf('create or replace function security.d74_job_judged_v1'))
  for (const input of ['pipeline.mapping_module_state', 'pipeline.uni_adapter_mapping_versions', 'pipeline.calendar_qualify_decisions', 'pipeline.reader_rules', "s.key like 'd74.%'", 'security.d74_build_key_v1()'])
    expect(key).toContain(input)
  expect(M1).toContain("select j.inputs_key = p_key and j.outcome in ('complete', 'held')")
  expect(M1.match(/cand\.ready or not security\.d74_job_settled_v1\(/g)).toHaveLength(2)
  expect(M1.match(/perform security\.d74_job_judged_v1\(/g)).toHaveLength(2)
})

test('item 3: only own-site pages reach a university batch; a shared host is scoped by the mapping url_pattern', () => {
  expect(M2).toContain("and security.provider_page_host_v1(p_provider,e.source_url)=''own''")
  expect(M2).toContain('security.d74_url_in_mapping_v1(p_provider,manifest.mappings,e.source_url)')
  expect(M2).toContain("cross join (select security.d74_shared_hosts_v1(p_provider) hosts) scope")
  expect(M2).toContain("mv.mapping->>'url_pattern'")
  expect(M2).toContain('return not v_read;')     // no readable pattern keeps the page
})

test('item 4: stuck brain items are surfaced hourly with alerts per class and one COORD relay; thresholds are settings', () => {
  expect(M3).toContain("'pipeline','brain.exception_alert_after_minutes'")
  expect(M3).toContain("'pipeline','brain.exception_alert_batch'")
  expect(M3).toContain("security.pipeline_num_v1('brain.exception_alert_after_minutes', 60)")
  expect(M3).toContain("security.pipeline_num_v1('brain.exception_alert_batch', 200)")
  expect(M3).toContain('create table if not exists pipeline.brain_exception_notices')
  expect(M3).toContain("'brain-exception:' || cls.class_key || ':' || v_tag")
  expect(M3).toContain("perform security.relay_post_v1('BRAIN', 'COORD', v_msg")
  expect(M3).toContain('perform security.brain_exception_notify_v1();  -- gold1-fix item 4')
})

test('item 5: a newer finished real run counts as progress; a superseded stall closes with outcome superseded', () => {
  expect(M3).toContain('and not coalesce(n.sandbox,false) and n.started_at > f.flagged_at and n.state=\'done\'')
  expect(M3).toContain("when security.brain_stall_superseded_v1(work.gap_id,work.flag_id) then ''superseded''")
  expect(M3).toContain("when outcome=''superseded'' then ''solved''")
})

test('items 6 and 7: the re-find checks the active link, stamps its proof, sees metadata.course_id pages and reads values once; a D74 reason from another page is not used', () => {
  expect(M4).toContain('security.course_page_link_matches_store_v1(v_pid, p_course)')
  expect(M4).toContain("set identity_basis = case v_best->>'proof' when 'cricos_code' then 'cricos_code' else 'adapter_code' end, evidence_id = (v_best->>'evidence_id')::uuid")
  expect(M4).toContain("where e.metadata->>'course_id' = p_course::text and e.storage_path is not null")
  expect(M4).toContain('reg as materialized (')
  expect(M4).toContain('security.course_code_in_url_v1(p.url, v_code_pats) addr_code')
  expect(M4).toContain('and security.d74_same_course_page_v1(v_provider, v_link.url, de.source_url)')
  expect(M4).toMatch(/read-back is not the intended body/)
})

test('items 8 and 9: the calendar recorder takes the capture that prints the quotes, a named capture, or an own-page-linked document; held plan stages are stalls', () => {
  expect(M5).toContain("order by security.calendar_quotes_printed_v1(r.output ->> 'text', p_quotes) desc, e.captured_at desc nulls last, e.id limit 1;")
  expect(M5).toContain("current_setting('cf.calendar_record_evidence', true)")
  expect(M5).toContain('create or replace function security.calendar_decision_record_evidence_v1(')
  expect(M5).toContain('security.calendar_source_linked_from_own_v1(p_provider, p_url)')
  expect(M5).toContain("v_class := case when p_reason = 'NO_COURSE_PAGE_PATTERN' then 'plan_gate_failure' else 'stall' end;")
  expect(M5).toContain("when p_stage in ('plan','ai_plan') then 'stall'")
})

test('no catalogue value, no job, nothing dropped or deleted; every new function is closed to public roles', () => {
  for (const m of ALL) {
    expect(m).not.toMatch(/https?:\/\/(?!\(|\[)[a-z0-9.-]+\.(edu|ac|com|org)\b/i)
    expect(m).not.toMatch(/\bdrop\s+(function|table|trigger|index)\b/i)
    expect(m).not.toMatch(/^\s*(delete|truncate)\b/im)
    expect(m).not.toMatch(/cron\.(schedule|alter_job)\s*\(/)
    for (const f of m.matchAll(/create or replace function (security\.[a-z0-9_]+)\(/g)) expect(m, f[1]).toMatch(new RegExp(`(revoke all on function ${f[1].replace('.', '\\.')}\\(|is not the expected live body)`))
  }
})
