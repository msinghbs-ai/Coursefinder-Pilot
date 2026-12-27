-- CF-247 s2222 AdmitNow-AdmitStepOutcomes, fix inside the approved item (COORD-S1 release 316 §2; SS-Programme-Control R315 HOLD 21:16; MANDATE-V743
-- §4: a fix inside an approved item needs no new name). QA's draft #2623 (head 21a95829) is its test, carried in this change.
-- General dispatch engine; no catalogue value; no setting value changed. Reporting only: no value path, writer or fence is touched.
--   * The fault. security.mdg_cycle_admit_empty_v1 (s2220) started from pipeline.reader_job_item_results, a view that inner-joins each job item to
--     its stored result. An item with no result (status failed or refused, receipt 'missing', result_reader_version 'none'; 10,186 such items
--     live, the newest 20 Dec) never appears there, so beside an ok item with no value it was not counted, and its scoped course could end the
--     admit step with no outcome at all.
--   * Now the helper starts from every item of the job (pipeline.reader_job_items) and takes the stored result where there is one (left join on
--     evidence, route and reader version, the view's own join). An item with no result is held read_<its receipt> (read_missing), an item whose
--     result failed read_<status>, as before, and an ok item with no value keeps the reader's own status. So every scoped course the job read
--     has exactly one outcome. Courses outside the write scope, the writer-that-wrote case (null) and the field outside the scope are unchanged.
-- Live definition replaced (read 27 Dec 2026 21:55 AEDT; the migration stops if it differs):
--   security.mdg_cycle_admit_empty_v1(uuid,text,jsonb,uuid[])   prosrc md5 ec3104726d2a2ef6341f0ac61feb31e5
-- Not changed: security.mdg_cycle_admit_v1 and its callers, the writers, the fence, the validator's qualified set, the D74 build key, every job,
-- schedule and setting (checked below). G3 untouched. Nothing dropped or deleted. No temporary objects. No row written.
-- Replaces: the results-view start of security.mdg_cycle_admit_empty_v1 (s2220), which missed items with no stored result
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2222-admit-step-missing-receipt-contract.spec.mjs; tests/uat/cf-247-untether-ondemand-mixed-missing-receipt-contract.spec.mjs (QA, #2623);
--   rolled-back database test supabase/tests/s2222_admit_step_missing_receipt.sql
set local lock_timeout = '5s';  -- fixed: lock wait for the function change

do $guard$
declare v text;
begin
  select md5(prosrc) into v from pg_proc where oid = 'security.mdg_cycle_admit_empty_v1(uuid,text,jsonb,uuid[])'::regprocedure;
  if v is distinct from 'ec3104726d2a2ef6341f0ac61feb31e5' then raise exception 's2222: security.mdg_cycle_admit_empty_v1 is not the body read (%)', v; end if;
  perform set_config('s2222.validator_md5', security.pilot_write_validator_md5_v1(), true);
  perform set_config('s2222.build_key', security.d74_build_key_v1(), true);
  perform set_config('s2222.cron', (select count(*)::text from cron.job where active), true);
end $guard$;

create or replace function security.mdg_cycle_admit_empty_v1(p_job uuid, p_domain text, p_result jsonb, p_courses uuid[])
returns jsonb
language sql
stable
security definer
set search_path to ''
as $fn$
  -- CF-247 s2220 (release 277 §3): for a governed writer result that wrote nothing (no admit counts), one held outcome per course of the scope
  -- the job read (bound page), keyed held:<the reader's own status for the field>, and the counts of those keys; null for a writer that wrote.
  -- p_courses null: every course; an empty array: none (the field is outside the write scope)
  -- CF-247 s2222 (release 316 §2): every item of the job, with its stored result where there is one; an item with no result is held
  -- read_<its receipt> (read_missing), so a missing sibling of an ok no-value item is counted and every scoped course has one outcome
  with per as (
    select g.course_id,
           min(case when r.evidence_id is null then 'read_' || coalesce(nullif(btrim(i.receipt), ''), nullif(btrim(i.status), ''), 'missing')
                    when r.status <> 'ok' then 'read_' || r.status
                    when p_domain = 'fees' then coalesce(nullif(btrim(r.output->>'fee_status'), ''), 'no_fee_reading')
                    else coalesce(nullif(btrim(r.output->>'intake_status'), ''), 'no_intake_reading') end) k
      from pipeline.reader_job_items i
      left join pipeline.reader_job_results r on r.evidence_id = i.evidence_id and r.route = i.route and r.reader_version = i.result_reader_version
      join pipeline.coverage_course_pages g on g.evidence_id = i.evidence_id and g.status = 'bound'
     where i.job_id = p_job
       and (p_courses is null or g.course_id = any (p_courses))
       and not coalesce(r.status = 'ok' and case p_domain when 'fees' then jsonb_typeof(r.output->'fee') = 'object'
                                                          else r.output->>'intake_status' = 'read' end, false)
     group by g.course_id
  )
  select case when p_result is null or p_domain not in ('fees', 'intakes') or jsonb_typeof(p_result #> '{admit,counts}') = 'object' then null
         else jsonb_build_object(
                'outcomes', coalesce((select jsonb_agg(jsonb_build_object('course_id', per.course_id, 'key', 'held:' || per.k, 'n', 1) order by per.course_id) from per), '[]'::jsonb),
                'counts', coalesce((select jsonb_object_agg(z.k, z.n) from (select 'held:' || per.k k, count(*) n from per group by 1) z), '{}'::jsonb)) end
$fn$;
comment on function security.mdg_cycle_admit_empty_v1(uuid, text, jsonb, uuid[]) is 'CF-247 s2220 (release 277 §3), s2222 (release 316 §2): why a governed writer that wrote nothing wrote nothing: one held:<reader status> outcome per course of the write scope the job read, every item counted (an item with no stored result is held read_<its receipt>), and their counts; null for a writer that wrote.';

do $post$
begin
  if not exists (select 1 from pg_proc p where p.oid = 'security.mdg_cycle_admit_empty_v1(uuid,text,jsonb,uuid[])'::regprocedure and p.prosecdef
                    and p.proconfig = array['search_path=""'] and p.prosrc like '%from pipeline.reader_job_items i%'
                    and p.prosrc like '%left join pipeline.reader_job_results r on r.evidence_id = i.evidence_id and r.route = i.route and r.reader_version = i.result_reader_version%'
                    and p.prosrc not like '%pipeline.reader_job_item_results%') then
    raise exception 's2222: the helper does not count every item of the job'; end if;
  if exists (select 1 from information_schema.routine_privileges where specific_schema = 'security' and routine_name = 'mdg_cycle_admit_empty_v1'
              and grantee in ('PUBLIC', 'anon', 'authenticated')) then
    raise exception 's2222: the helper is open to a public role'; end if;
  if security.pilot_write_validator_md5_v1() is distinct from current_setting('s2222.validator_md5', true) then
    raise exception 's2222: the validator qualified set moved'; end if;
  if security.d74_build_key_v1() is distinct from current_setting('s2222.build_key', true) then
    raise exception 's2222: the D74 build key moved'; end if;
  if (select count(*)::text from cron.job where active) is distinct from current_setting('s2222.cron', true) then
    raise exception 's2222: the active jobs moved'; end if;
end $post$;
