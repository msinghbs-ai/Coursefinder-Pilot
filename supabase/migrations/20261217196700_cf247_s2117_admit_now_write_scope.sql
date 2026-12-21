-- CF-247 s2117 Engine-ReaderGateMaintenance: a chosen-course Admit now request writes only its chosen courses and fields; the cycle's writes are
-- attributed by the rows its writers actually wrote (COORD (S2-COORD) release 100 §1, release 101 §1; S3-Build QA 21 Dec 10:28 "P0 CHANGES").
--   * Defect (P0 for chosen-course requests, generic): security.admit_now_read_v1 starts the unit's read with the university only
--     ({"provider_ids": [...]}), so the controller cycle's admit step (security.mdg_cycle_admit_v1) hands every course of the university with a
--     reading to the governed fee writer, and calls the intake writer although the request named fees only. Seen live: a request for one course
--     and fees wrote fees for five courses of that university (four never asked for). The values came from each course's own bound page through
--     the governed writer, so they stand; the fault is scope.
--   * Second defect (attribution): pipeline.mdg_cycle_admitted_rows_v1 credits a cycle with every active intake row on the evidence its jobs read,
--     with no time bound and whatever the job's field, and with every active fee row re-verified after the cycle started, with no upper bound. So a
--     fees-only cycle was credited with intake rows it never wrote (its intake writer counted 0 admitted), and an older intakes cycle that read the
--     same pages was credited with the new fee rows.
--   * Fix:
--       - a request may carry a write scope ({"write_scope": {"course_ids": [...], "fields": [...]}}), checked by the new
--         security.ondemand_write_scope_v1 when the request is recorded (public.admin_ondemand_run_v1: active courses of the request's universities;
--         fields fees and intakes). No write scope, as today, writes every course and field. Admit now sends its unit's chosen courses (none for a
--         whole-university unit) and its fields.
--       - security.ondemand_start_one_v1 records the scope on the university run it starts (stage_state.ondemand.write_scope, the courses of that
--         university only). A request joining an open run widens the run's scope to the union (security.ondemand_run_write_scope_join_v1); a request
--         with no scope makes it unlimited.
--       - security.mdg_cycle_admit_v1 reads its run's write scope. The container still reads the whole university (compute). The writers are called
--         only for the fields in scope; the governed writers (new security.reader_job_admit_fees_governed_v2 and ..._intakes_governed_v2, v1 now
--         calling them with no limit) claim and write only courses in scope, through the existing native writers, which take only the scope's courses
--         (the fence's scope_courses). This covers the release 95 §3 differing-value and duplicate-slot hand-off, which goes through the same fee
--         writer. Courses with a reading outside the scope are counted per field as out_of_scope (not written, no receipt) in the cycle report, its
--         answer and the Admit now unit's counts (security.admit_now_add_v1, security.admit_now_zero_v1).
--       - the cycle records each row its writers wrote (outcome admitted) in the new ledger pipeline.mdg_cycle_writes (cycle, job, field, course,
--         row), and marks its report writes_ledger. pipeline.mdg_cycle_admitted_rows_v1 reads the ledger for such cycles; for an older cycle it keeps
--         only a job's own field, only when that job's writer reported admitted rows, and fee rows verified between the cycle's start and its
--         admission. The C23 read-back and the on-demand per-field receipts read this view, so they now count only what the cycle wrote.
--     Locks, Layer 4, fences, the validator, publishing and the read-back are unchanged. Whole-university requests write as before.
--   * QA HOLDs 21 Dec 16:22 (joined counts, joined unchanged totals): each report entry keeps its writer's row outcomes by course and outcome
--     key (new security.admit_writer_outcomes_v1). A unit of chosen courses (security.admit_now_unit_project_v1) takes out every writer key the
--     run answer summed for the cycle and shows only its own courses' writer outcomes and fenced holds; its unchanged count is its own courses'
--     unchanged writer rows plus its own courses' cohort keys of the field routed UNCHANGED_EVIDENCE that no job of the field read, and
--     security.admit_now_read_v1 adds the cycle's whole field:UNCHANGED_EVIDENCE count only for a whole-university unit.
-- No value is written by this migration. G3 untouched. Nothing dropped or deleted. No catalogue value in code. No job, schedule or spend.
-- Replaces: the university-wide admit of a chosen-course on-demand request; evidence-only cycle attribution
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2117-admit-now-write-scope-contract.spec.mjs; rolled-back database test supabase/tests/s2117_admit_now_write_scope.sql.

set local lock_timeout = '10s';  -- fixed: lock wait for the function definitions

create table if not exists pipeline.mdg_cycle_writes (
  cycle_id   uuid not null,
  job_id     uuid not null,
  domain     text not null check (domain in ('fees', 'intakes')),
  course_id  uuid not null,
  row_id     uuid not null,
  written_at timestamptz not null default now(),
  primary key (cycle_id, domain, row_id)
);
comment on table pipeline.mdg_cycle_writes is 'CF-247 s2117 (release 100 §1): the canonical fee and intake rows each controller cycle''s governed writers wrote (outcome admitted), one row per cycle, field and written row, with its reader job and course. pipeline.mdg_cycle_admitted_rows_v1 reads it for cycles whose report says writes_ledger.';
create index if not exists mdg_cycle_writes_course on pipeline.mdg_cycle_writes (course_id);
alter table pipeline.mdg_cycle_writes enable row level security;
revoke all on table pipeline.mdg_cycle_writes from public, anon, authenticated;

create or replace function security.ondemand_write_scope_v1(p_scope jsonb, p_providers uuid[], p_provider uuid default null)
returns jsonb
language plpgsql
stable
security definer
set search_path to ''
as $function$
-- CF-247 s2117 (release 100 §1; QA 11:13): the write scope a request names, checked, as a per-field allow-list: null when it names none (every
-- course and field is written, as before); otherwise {"fees": [course ids] | "all", "intakes": [...] | "all"}, built from the request's
-- {"course_ids": [...]} (active courses of the request's universities; absent: all) and {"fields": [...]} (fees, intakes; absent: both). A field
-- not named is not written; an empty list writes nothing of that field. The read is not limited. With p_provider the course lists are cut to
-- that university's courses (one run per university).
declare w jsonb := case when jsonb_typeof(p_scope) = 'object' then p_scope->'write_scope' end; v_ids uuid[]; v_fields text[];
begin
  if w is null or w = 'null'::jsonb then return null; end if;
  if jsonb_typeof(w) <> 'object' or exists (select 1 from jsonb_object_keys(w) k where k not in ('course_ids', 'fields')) then
    raise exception 'INVALID_INPUT: write_scope is an object with course_ids and fields' using errcode = '22023';
  end if;
  if w ? 'course_ids' and w->'course_ids' <> 'null'::jsonb then
    if jsonb_typeof(w->'course_ids') <> 'array'
       or exists (select 1 from jsonb_array_elements(w->'course_ids') e where jsonb_typeof(e) <> 'string' or not pg_input_is_valid(e #>> '{}', 'uuid')) then
      raise exception 'INVALID_INPUT: write_scope course_ids is a list of course ids' using errcode = '22023';
    end if;
    v_ids := array(select distinct e::uuid from jsonb_array_elements_text(w->'course_ids') e);
    if exists (select 1 from unnest(v_ids) c
                where not exists (select 1 from catalogue.courses x where x.id = c and x.lifecycle_status = 'active' and x.provider_id = any (coalesce(p_providers, '{}'::uuid[])))) then
      raise exception 'INVALID_INPUT: write_scope course_ids must be active courses of the scope''s universities' using errcode = '22023';
    end if;
    if p_provider is not null then
      v_ids := array(select c from unnest(v_ids) c join catalogue.courses x on x.id = c where x.provider_id = p_provider);
    end if;
  end if;
  if w ? 'fields' and w->'fields' <> 'null'::jsonb then
    if jsonb_typeof(w->'fields') <> 'array'
       or exists (select 1 from jsonb_array_elements(w->'fields') e where jsonb_typeof(e) <> 'string' or e #>> '{}' not in ('fees', 'intakes')) then
      raise exception 'INVALID_INPUT: write_scope fields are fees and intakes' using errcode = '22023';
    end if;
    v_fields := array(select distinct e from jsonb_array_elements_text(w->'fields') e);
  end if;
  return (select coalesce(jsonb_object_agg(f, case when v_ids is null then to_jsonb('all'::text) else to_jsonb(array(select c from unnest(v_ids) c order by c)) end), '{}'::jsonb)
            from unnest(coalesce(v_fields, array['fees', 'intakes'])) f);
end $function$;
comment on function security.ondemand_write_scope_v1(jsonb, uuid[], uuid) is
  'CF-247 s2117 (release 100 §1): the checked write scope of an on-demand request as a per-field allow-list (fees, intakes: course ids or all), cut to one university when given; null: no limit.';
revoke all on function security.ondemand_write_scope_v1(jsonb, uuid[], uuid) from public, anon, authenticated;

create or replace function security.ondemand_write_scope_merge_v1(a jsonb, b jsonb)
returns jsonb
language sql
immutable
set search_path to ''
as $function$
  -- CF-247 s2117 (QA 11:13): two requests on one run, field by field: no scope on either side is no limit; otherwise each field that either side
  -- names holds the union of its course lists ("all" on either side stays "all" for that field only); a field neither names is not written. A join
  -- never lets one request's courses reach another request's field.
  select case when a is null or b is null or jsonb_typeof(a) <> 'object' or jsonb_typeof(b) <> 'object' then null
         else (select coalesce(jsonb_object_agg(k.f,
                 case when a -> k.f = '"all"'::jsonb or b -> k.f = '"all"'::jsonb then '"all"'::jsonb
                      else (select coalesce(jsonb_agg(z.x order by z.x), '[]'::jsonb)
                              from (select jsonb_array_elements_text(case when jsonb_typeof(a -> k.f) = 'array' then a -> k.f else '[]'::jsonb end) x
                                    union select jsonb_array_elements_text(case when jsonb_typeof(b -> k.f) = 'array' then b -> k.f else '[]'::jsonb end)) z) end), '{}'::jsonb)
                 from (select jsonb_object_keys(a) f union select jsonb_object_keys(b)) k) end
$function$;
revoke all on function security.ondemand_write_scope_merge_v1(jsonb, jsonb) from public, anon, authenticated;

create or replace function security.ondemand_run_write_scope_join_v1(p_state jsonb, p_scope jsonb)
returns jsonb
language sql
immutable
set search_path to ''
as $function$
  -- CF-247 s2117: a request joining an open on-demand run widens the run's write scope (a run with no scope stays unlimited)
  select case when m is null then p_state #- '{ondemand,write_scope}' else jsonb_set(p_state, '{ondemand,write_scope}', m) end
    from (select security.ondemand_write_scope_merge_v1(p_state->'ondemand'->'write_scope', p_scope) m) z
$function$;
revoke all on function security.ondemand_run_write_scope_join_v1(jsonb, jsonb) from public, anon, authenticated;

create or replace function security.ondemand_write_scope_allows_v1(p_scope jsonb, p_field text)
returns boolean
language sql
immutable
set search_path to ''
as $function$
  -- CF-247 s2117: the write scope lets this field be written (no scope: yes; otherwise only a field it names)
  select jsonb_typeof(p_scope) is distinct from 'object' or p_scope ? p_field
$function$;
revoke all on function security.ondemand_write_scope_allows_v1(jsonb, text) from public, anon, authenticated;

create or replace function security.ondemand_write_scope_courses_v1(p_scope jsonb, p_field text)
returns uuid[]
language sql
immutable
set search_path to ''
as $function$
  -- CF-247 s2117: the courses the write scope allows for this field (null: every course; a field it does not name: none)
  select case when jsonb_typeof(p_scope) is distinct from 'object' or p_scope -> p_field = '"all"'::jsonb then null
              when jsonb_typeof(p_scope -> p_field) = 'array'
                then array(select e::uuid from jsonb_array_elements_text(p_scope -> p_field) e where pg_input_is_valid(e, 'uuid'))
              else '{}'::uuid[] end
$function$;
revoke all on function security.ondemand_write_scope_courses_v1(jsonb, text) from public, anon, authenticated;

create or replace function security.reader_job_out_of_scope_v1(p_job uuid, p_field text)
returns jsonb
language sql
stable
security definer
set search_path to ''
as $function$
  -- CF-247 s2117: a field the write scope leaves out: its writer is not called; the courses with a reading of it are counted out_of_scope
  select jsonb_build_object('job', p_job, 'governed', false, 'note', 'field not in the write scope',
           'out_of_scope', count(distinct g.course_id))
    from pipeline.reader_job_item_results r join pipeline.coverage_course_pages g on g.evidence_id = r.evidence_id and g.status = 'bound'
   where r.job_id = p_job and r.status = 'ok'
     and case p_field when 'fees' then jsonb_typeof(r.output->'fee') = 'object' when 'intakes' then r.output->>'intake_status' = 'read' else false end
$function$;
revoke all on function security.reader_job_out_of_scope_v1(uuid, text) from public, anon, authenticated;

-- the governed writers, with a course limit (null: every course, as before); v1 keeps its signature and calls v2 with no limit (one body)
create or replace function security.reader_job_admit_fees_governed_v2(p_job uuid, p_owner text, p_courses uuid[])
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
-- CF-247 s2117 (release 100 §1): claims and writes only the courses of the write scope; courses with a reading outside it are counted out_of_scope
declare v_all uuid[]; v_courses uuid[]; v_fence jsonb; v_out jsonb; v_oos int;
begin
  select array_agg(distinct g.course_id) into v_all
    from pipeline.reader_job_item_results r join pipeline.coverage_course_pages g on g.evidence_id = r.evidence_id and g.status = 'bound'
   where r.job_id = p_job and r.status = 'ok' and jsonb_typeof(r.output->'fee') = 'object';
  v_courses := case when p_courses is null then v_all else array(select c from unnest(coalesce(v_all, '{}'::uuid[])) c where c = any (p_courses)) end;
  v_oos := coalesce(cardinality(v_all), 0) - coalesce(cardinality(v_courses), 0);
  if coalesce(cardinality(v_courses), 0) = 0 then
    return jsonb_build_object('job', p_job, 'governed', false, 'out_of_scope', v_oos,
                              'note', case when coalesce(cardinality(v_all), 0) = 0 then 'no fee readings' else 'no fee readings in the write scope' end);
  end if;
  v_fence := security.mdg_governed_begin_v1(coalesce(nullif(btrim(p_owner), ''), 'reader_job:' || p_job::text), v_courses, array['fees'], null);
  -- the native writer takes only rows of claimed courses (native_fee_admit_v1 presents the fence; held courses are counted, not written);
  -- with a course limit the fence also names the scope's courses, and the row builder takes only those
  v_out := security.reader_job_admit_fees_v1(p_job, v_fence || case when p_courses is null then '{}'::jsonb else jsonb_build_object('scope_courses', to_jsonb(v_courses)) end);
  perform security.mdg_governed_end_v1(v_fence, 'reader_job_admit');
  -- QA HOLD 21 Dec 14:47: the fenced courses are kept by course and field, so a unit of chosen courses counts only its own holds
  return jsonb_build_object('job', p_job, 'governed', true, 'claimed', jsonb_array_length(v_fence->'claimed'), 'held', jsonb_array_length(v_fence->'held'),
                            'held_courses', coalesce(v_fence->'held', '[]'::jsonb), 'out_of_scope', v_oos, 'admit', v_out);
end $function$;
comment on function security.reader_job_admit_fees_governed_v2(uuid, text, uuid[]) is
  'CF-247 s2117: the governed fee admit of one fields job, limited to the given courses (null: every course); others counted out_of_scope.';
revoke all on function security.reader_job_admit_fees_governed_v2(uuid, text, uuid[]) from public, anon, authenticated;

create or replace function security.reader_job_admit_intakes_governed_v2(p_job uuid, p_owner text, p_courses uuid[])
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
-- CF-247 s2117 (release 100 §1): claims and writes only the courses of the write scope; courses with a reading outside it are counted out_of_scope
declare v_all uuid[]; v_courses uuid[]; v_fence jsonb; v_out jsonb; v_oos int;
begin
  select array_agg(distinct g.course_id) into v_all
    from pipeline.reader_job_item_results r join pipeline.coverage_course_pages g on g.evidence_id = r.evidence_id and g.status = 'bound'
   where r.job_id = p_job and r.status = 'ok' and r.output->>'intake_status' = 'read';
  v_courses := case when p_courses is null then v_all else array(select c from unnest(coalesce(v_all, '{}'::uuid[])) c where c = any (p_courses)) end;
  v_oos := coalesce(cardinality(v_all), 0) - coalesce(cardinality(v_courses), 0);
  if coalesce(cardinality(v_courses), 0) = 0 then
    return jsonb_build_object('job', p_job, 'governed', false, 'out_of_scope', v_oos,
                              'note', case when coalesce(cardinality(v_all), 0) = 0 then 'no intake readings' else 'no intake readings in the write scope' end);
  end if;
  v_fence := security.mdg_governed_begin_v1(coalesce(nullif(btrim(p_owner), ''), 'reader_job:' || p_job::text), v_courses, array['intakes'], null);
  v_out := security.reader_job_admit_intakes_v1(p_job, v_fence || case when p_courses is null then '{}'::jsonb else jsonb_build_object('scope_courses', to_jsonb(v_courses)) end);
  perform security.mdg_governed_end_v1(v_fence, 'reader_job_admit_intakes');
  return jsonb_build_object('job', p_job, 'governed', true, 'claimed', jsonb_array_length(v_fence->'claimed'), 'held', jsonb_array_length(v_fence->'held'),
                            'held_courses', coalesce(v_fence->'held', '[]'::jsonb), 'out_of_scope', v_oos, 'admit', v_out);
end $function$;
comment on function security.reader_job_admit_intakes_governed_v2(uuid, text, uuid[]) is
  'CF-247 s2117: the governed intake admit of one fields job, limited to the given courses (null: every course); others counted out_of_scope.';
revoke all on function security.reader_job_admit_intakes_governed_v2(uuid, text, uuid[]) from public, anon, authenticated;

create or replace function security.admit_writer_outcomes_v1(p_rows jsonb)
returns jsonb
language sql
immutable
set search_path to ''
as $function$
  -- CF-247 s2117 (QA HOLD 21 Dec 16:22, "Joined counts"): one governed writer's row outcomes kept by course and outcome key, the same key the
  -- writer counts by (outcome, or outcome:reason), so a unit of chosen courses can show its own writer outcomes and none of another unit's
  select coalesce(jsonb_agg(jsonb_build_object('course_id', z.c, 'key', z.k, 'n', z.n) order by z.c, z.k), '[]'::jsonb)
    from (select r->>'course_id' c, (r->>'outcome') || coalesce(':' || (r->>'reason'), '') k, count(*) n
            from jsonb_array_elements(case when jsonb_typeof(p_rows) = 'array' then p_rows else '[]'::jsonb end) r
           where pg_input_is_valid(r->>'course_id', 'uuid') and r->>'outcome' is not null
           group by 1, 2) z
$function$;
revoke all on function security.admit_writer_outcomes_v1(jsonb) from public, anon, authenticated;
comment on function security.admit_writer_outcomes_v1(jsonb) is
  'CF-247 s2117: a governed writer''s row outcomes as [{course_id, key, n}], key as the writer counts it (outcome or outcome:reason); kept in the cycle report per job.';

create or replace function pg_temp.cf_edit_def(p_sig regprocedure, p_md5 text, p_old text[], p_new text[])
returns void language plpgsql as $f$
declare v_def text := replace(pg_get_functiondef(p_sig), chr(13), ''); v_c int; i int;
begin
  if md5(v_def) <> p_md5 then raise exception 's2117 pre-check: % changed since it was read (definition md5 %)', p_sig, md5(v_def); end if;
  for i in 1 .. array_length(p_old, 1) loop
    v_c := (length(v_def) - length(replace(v_def, p_old[i], ''))) / length(p_old[i]);
    if v_c <> 1 then raise exception 's2117 pre-check: %: fragment % must occur exactly once (found %)', p_sig, i, v_c; end if;
    v_def := replace(v_def, p_old[i], p_new[i]);
  end loop;
  execute v_def;
end $f$;

-- v1 of both governed writers: one body (v2), no limit; each replaced only when its live definition is the one read
do $pc$
begin
  if md5(replace(pg_get_functiondef('security.reader_job_admit_fees_governed_v1(uuid,text)'::regprocedure), chr(13), '')) <> '04bd4f0d447b29c3abd56618ac657a89'
     or md5(replace(pg_get_functiondef('security.reader_job_admit_intakes_governed_v1(uuid,text)'::regprocedure), chr(13), '')) <> 'e71a62a981c1ac7d2539f5e483529ba7' then
    raise exception 's2117 pre-check: a governed writer changed since it was read';
  end if;
end $pc$;

create or replace function security.reader_job_admit_fees_governed_v1(p_job uuid, p_owner text default null)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
-- CF-247 s2117: one body: the course-limited governed fee writer with no limit
begin
  return security.reader_job_admit_fees_governed_v2(p_job, p_owner, null);
end $function$;

create or replace function security.reader_job_admit_intakes_governed_v1(p_job uuid, p_owner text default null)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
-- CF-247 s2117: one body: the course-limited governed intake writer with no limit
begin
  return security.reader_job_admit_intakes_governed_v2(p_job, p_owner, null);
end $function$;

-- the native row builders take only the scope's courses when the fence names them
select pg_temp.cf_edit_def('security.reader_job_admit_fees_v1(uuid,jsonb)'::regprocedure, '3e25e8d68f1d397b7b265745b3e4f49c',
  array[$o4$     and upper(r.output->>'cricos') = upper(c.course_code) and (r.output->'fee'->>'year') is not null$o4$],
  array[$n4$     and upper(r.output->>'cricos') = upper(c.course_code) and (r.output->'fee'->>'year') is not null
     and (jsonb_typeof(p_fence->'scope_courses') is distinct from 'array' or p_fence->'scope_courses' ? g.course_id::text)  -- CF-247 s2117: the write scope$n4$]);

select pg_temp.cf_edit_def('security.reader_job_admit_intakes_v1(uuid,jsonb)'::regprocedure, '0a2fa34343ced91b88ccf4d848d55e28',
  array[$o5$res.output->>'intake_status' = 'read' and upper(res.output->>'cricos') = upper(c.course_code)$o5$],
  array[$n5$res.output->>'intake_status' = 'read' and upper(res.output->>'cricos') = upper(c.course_code)
       and (jsonb_typeof(p_fence->'scope_courses') is distinct from 'array' or p_fence->'scope_courses' ? g.course_id::text)  -- CF-247 s2117: the write scope$n5$]);

-- the cycle's admit: writers only for the fields and courses of its run's write scope; out_of_scope counted; the rows written go to the ledger
select pg_temp.cf_edit_def('security.mdg_cycle_admit_v1(uuid)'::regprocedure, 'a4e2872d93a72c271ecfec83ab55ff5d',
  array[
$o6$v_refkeys jsonb; v_unch int;$o6$,
$o7$  for jb in select x #>> '{}' from jsonb_array_elements(cy.jobs) x loop
    v_dom := coalesce(cy.job_domains->>jb, 'both');  -- s1651: a job admits the module it was started for (a job not named: both)
    v_f := case when v_dom in ('fees', 'both') then security.reader_job_admit_fees_governed_v1(jb::uuid, 'mdg_cycle:' || p_cycle) end;
    v_i := case when v_dom in ('intakes', 'both') then security.reader_job_admit_intakes_governed_v1(jb::uuid, 'mdg_cycle:' || p_cycle) end;$o7$,
$o8$jsonb_build_array(jsonb_build_object('job', jb, 'claimed', v_f->'claimed',$o8$,
$o9$jsonb_build_array(jsonb_build_object('job', jb, 'claimed', v_i->'claimed',$o9$,
$o10$  end loop;
  -- s1619 (C23 source outcomes): every cohort key of the cycle's bursts has one (recorded at start, counted in cy.sources)$o10$,
$o11$report = report || jsonb_build_object('fees', v_fees, 'intakes', v_int, 'readback_not_showing', v_wrong, 'c23', v_c23, 'stop', v_stop)$o11$,
$o12$'unchanged', v_unch, 'c23', v_c23, 'stop', null)$o12$,
$o13$  return jsonb_build_object('cycle', p_cycle, 'fees', v_fees, 'intakes', v_int, 'readback_not_showing', v_wrong, 'c23', v_c23, 'stop', v_stop, 'bursts', v_step->'bursts');$o13$],
  array[
$n6$v_refkeys jsonb; v_unch int;
        v_ws jsonb; v_oos jsonb := jsonb_build_object('fees', 0, 'intakes', 0);  -- CF-247 s2117$n6$,
$n7$  -- CF-247 s2117 (release 100 §1): the write scope of the on-demand run that started this cycle (none: every course and field, as before).
  -- The container read the whole university; the writers are called only for the scope's fields and write only its courses; courses with a
  -- reading outside the scope are counted out_of_scope (not written, no receipt)
  select u.stage_state->'ondemand'->'write_scope' into v_ws from pipeline.university_runs u
   where u.stage_state->>'cycle' = p_cycle::text and jsonb_typeof(u.stage_state->'ondemand') = 'object' order by u.started_at desc limit 1;
  if jsonb_typeof(v_ws) is distinct from 'object' then v_ws := null; end if;
  for jb in select x #>> '{}' from jsonb_array_elements(cy.jobs) x loop
    v_dom := coalesce(cy.job_domains->>jb, 'both');  -- s1651: a job admits the module it was started for (a job not named: both)
    v_f := case when v_dom in ('fees', 'both') then
             case when security.ondemand_write_scope_allows_v1(v_ws, 'fees') then security.reader_job_admit_fees_governed_v2(jb::uuid, 'mdg_cycle:' || p_cycle, security.ondemand_write_scope_courses_v1(v_ws, 'fees'))
                  else security.reader_job_out_of_scope_v1(jb::uuid, 'fees') end end;
    v_i := case when v_dom in ('intakes', 'both') then
             case when security.ondemand_write_scope_allows_v1(v_ws, 'intakes') then security.reader_job_admit_intakes_governed_v2(jb::uuid, 'mdg_cycle:' || p_cycle, security.ondemand_write_scope_courses_v1(v_ws, 'intakes'))
                  else security.reader_job_out_of_scope_v1(jb::uuid, 'intakes') end end;
    v_oos := jsonb_build_object('fees', (v_oos->>'fees')::int + coalesce((v_f->>'out_of_scope')::int, 0),
                                'intakes', (v_oos->>'intakes')::int + coalesce((v_i->>'out_of_scope')::int, 0));
    -- CF-247 s2117: each row this job's writers wrote (outcome admitted), for the cycle's attribution (pipeline.mdg_cycle_admitted_rows_v1)
    insert into pipeline.mdg_cycle_writes (cycle_id, job_id, domain, course_id, row_id)
    select p_cycle, jb::uuid, z.d, (z.r->>'course_id')::uuid, (z.r->>z.k)::uuid
      from (select 'fees'::text d, 'fee_id'::text k, e r
              from jsonb_array_elements(case when jsonb_typeof(v_f #> '{admit,rows}') = 'array' then v_f #> '{admit,rows}' else '[]'::jsonb end) e
            union all
            select 'intakes', 'intake_id', e
              from jsonb_array_elements(case when jsonb_typeof(v_i #> '{admit,rows}') = 'array' then v_i #> '{admit,rows}' else '[]'::jsonb end) e) z
     where z.r->>'outcome' = 'admitted' and pg_input_is_valid(z.r->>z.k, 'uuid') and pg_input_is_valid(z.r->>'course_id', 'uuid')
    on conflict do nothing;$n7$,
$n8$jsonb_build_array(jsonb_build_object('job', jb, 'out_of_scope', v_f->'out_of_scope', 'held_courses', v_f->'held_courses', 'claimed', v_f->'claimed',
                 'outcomes', security.admit_writer_outcomes_v1(v_f #> '{admit,rows}'), $n8$,
$n9$jsonb_build_array(jsonb_build_object('job', jb, 'out_of_scope', v_i->'out_of_scope', 'held_courses', v_i->'held_courses', 'claimed', v_i->'claimed',
                 'outcomes', security.admit_writer_outcomes_v1(v_i #> '{admit,rows}'), $n9$,
$n10$  end loop;
  -- s1619 (C23 source outcomes): every cohort key of the cycle's bursts has one (recorded at start, counted in cy.sources)$n10$,
$n11$report = report || jsonb_build_object('fees', v_fees, 'intakes', v_int, 'readback_not_showing', v_wrong, 'c23', v_c23, 'stop', v_stop,
                                                 'write_scope', v_ws, 'out_of_scope', v_oos, 'writes_ledger', true)  -- CF-247 s2117$n11$,
$n12$'unchanged', v_unch, 'c23', v_c23, 'stop', null, 'writes_ledger', true)$n12$,
$n13$  return jsonb_build_object('cycle', p_cycle, 'fees', v_fees, 'intakes', v_int, 'readback_not_showing', v_wrong, 'c23', v_c23, 'stop', v_stop, 'bursts', v_step->'bursts',
                            'write_scope', v_ws, 'out_of_scope', v_oos);  -- CF-247 s2117$n13$]);

-- the request: a write scope is checked before anything is recorded
select pg_temp.cf_edit_def('public.admin_ondemand_run_v1(jsonb,text[],text)'::regprocedure, 'd8bf84122b784f99178fd74764193ddd',
  array[$o14$  v_providers := security.ondemand_scope_providers_v1(p_scope);$o14$],
  array[$n14$  v_providers := security.ondemand_scope_providers_v1(p_scope);
  perform security.ondemand_write_scope_v1(p_scope, v_providers);  -- CF-247 s2117 (release 100 §1): the write scope is checked first$n14$]);

-- the run: started with the request's write scope for its university; a joining request widens it
select pg_temp.cf_edit_def('security.ondemand_start_one_v1(uuid,uuid)'::regprocedure, '8ad135c58f9eb1173727a4f5bea7c652',
  array[
$o15$         set stage_state = jsonb_set(u.stage_state, '{ondemand,joined_requests}', coalesce(u.stage_state->'ondemand'->'joined_requests', '[]'::jsonb) || jsonb_build_array(q.id)),$o15$,
$o16$               'request', q.id, 'override', true, 'steps', case when v_all then null else to_jsonb(v_stage_steps) end))),$o16$],
  array[
$n15$         set stage_state = security.ondemand_run_write_scope_join_v1(  -- CF-247 s2117: the run's write scope widens to this request's
               jsonb_set(u.stage_state, '{ondemand,joined_requests}', coalesce(u.stage_state->'ondemand'->'joined_requests', '[]'::jsonb) || jsonb_build_array(q.id)),
               security.ondemand_write_scope_v1(q.scope, q.provider_ids, p_provider)),$n15$,
$n16$               'request', q.id, 'override', true, 'steps', case when v_all then null else to_jsonb(v_stage_steps) end,
               'write_scope', security.ondemand_write_scope_v1(q.scope, q.provider_ids, p_provider)))),  -- CF-247 s2117$n16$]);

create or replace function security.admit_now_unit_project_v1(p_o jsonb, p_cycle uuid, p_field text, p_courses uuid[])
returns jsonb
language sql
stable security definer
set search_path to ''
as $function$
  -- CF-247 s2117 (release 100 §1; QA 11:13, HOLDs 21 Dec 14:47 and 16:22): one field's run answer projected onto a unit of chosen courses.
  -- Receipts, admitted, first fill and refreshed: its own courses' receipts. Holds: every writer outcome the run answer summed for the whole cycle (the writers' count
  -- keys, and HELD:FENCED) is taken out and replaced by the unit's own courses' writer outcomes (kept by course and outcome in the cycle report)
  -- and its own fenced courses; holds from elsewhere (a cycle stop, not read) stay. Unchanged: its own courses' unchanged writer rows plus its
  -- own courses' cohort keys of this field routed UNCHANGED_EVIDENCE at the cycle's start that no job of this field read (the cycle's
  -- field:UNCHANGED_EVIDENCE count, by course). Nothing of another unit's courses is copied
  with o as (select coalesce(p_o, '{}'::jsonb) o),
  y as (select * from pipeline.mdg_cycles x where x.id = p_cycle),
  ent as (select e from y cross join lateral jsonb_array_elements(case when jsonb_typeof(y.report->p_field) = 'array' then y.report->p_field else '[]'::jsonb end) e),
  rc as (select coalesce(jsonb_agg(r4), '[]'::jsonb) receipts, count(distinct r4->>'course_id') n
           from o, jsonb_array_elements(case when jsonb_typeof(o.o->'receipts') = 'array' then o.o->'receipts' else '[]'::jsonb end) r4
          where pg_input_is_valid(r4->>'course_id', 'uuid') and (r4->>'course_id')::uuid = any (p_courses)),
  allk as (select distinct c.key k from ent
             cross join lateral jsonb_each_text(case when jsonb_typeof(ent.e->'counts') = 'object' then ent.e->'counts' else '{}'::jsonb end) c
            where c.key not in ('admitted', 'unchanged')),
  own as (select x->>'key' k, sum((x->>'n')::numeric) n from ent
            cross join lateral jsonb_array_elements(case when jsonb_typeof(ent.e->'outcomes') = 'array' then ent.e->'outcomes' else '[]'::jsonb end) x
           where pg_input_is_valid(x->>'course_id', 'uuid') and (x->>'course_id')::uuid = any (p_courses) and x->>'n' ~ '^[0-9]+$'
             and x->>'key' <> 'admitted'
             -- a course the fence held is counted once, as HELD:FENCED (its rows the writer refused for want of the claim are that hold)
             and not exists (select 1 from jsonb_array_elements(case when jsonb_typeof(ent.e->'held_courses') = 'array' then ent.e->'held_courses' else '[]'::jsonb end) h
                               where h->>'course_id' = x->>'course_id')
           group by 1),
  ff as (select count(distinct (r4->>'course_id')) n from y, rc, jsonb_array_elements(rc.receipts) r4
          where not exists (select 1 from pipeline.refresh_revisions rp where rp.course_id = (r4->>'course_id')::uuid
                              and rp.projection_contract = 'courses' and rp.scope_key = p_field and rp.requested_at < y.started_at)),
  fh as (select count(distinct h->>'course_id') n from ent
           cross join lateral jsonb_array_elements(case when jsonb_typeof(ent.e->'held_courses') = 'array' then ent.e->'held_courses' else '[]'::jsonb end) h
          where pg_input_is_valid(h->>'course_id', 'uuid') and (h->>'course_id')::uuid = any (p_courses)),
  ue as (select count(*) n from y, pipeline.mdg_burst_cohort c
          where pg_input_is_valid(y.bursts->p_field->>'burst_id', 'uuid') and c.burst_id = (y.bursts->p_field->>'burst_id')::uuid
            and c.entity_type = 'course' and c.entity_id = any (p_courses) and c.domain = p_field
            and (select s.routed from pipeline.source_check_outcomes s
                  where s.entity_type = c.entity_type and s.entity_id = c.entity_id and s.domain = c.domain and s.scope_key = c.scope_key
                    and s.recorded_at >= y.started_at and s.recorded_at <= coalesce(y.admitted_at, now())
                  order by s.id desc limit 1) = 'UNCHANGED_EVIDENCE'
            and not exists (select 1 from jsonb_array_elements_text(case when jsonb_typeof(y.jobs) = 'array' then y.jobs else '[]'::jsonb end) j(job)
                              join pipeline.reader_job_item_results r on r.job_id::text = j.job and r.status = 'ok'
                              join pipeline.coverage_course_pages g on g.evidence_id = r.evidence_id and g.status = 'bound'
                             where g.course_id = c.entity_id and coalesce(y.job_domains->>j.job, 'both') = p_field))
  select o.o || jsonb_build_object('receipts', rc.receipts, 'admitted', rc.n, 'first_fill', ff.n, 'refreshed', rc.n - ff.n,
           'held_by_reason', ((coalesce(case when jsonb_typeof(o.o->'held_by_reason') = 'object' then o.o->'held_by_reason' end, '{}'::jsonb) - 'HELD:FENCED')
                               - coalesce((select array_agg(allk.k) from allk), '{}'::text[]))
                             || coalesce((select jsonb_object_agg(own.k, own.n) from own where own.k <> 'unchanged' and own.n > 0), '{}'::jsonb)
                             || case when fh.n > 0 then jsonb_build_object('HELD:FENCED', fh.n) else '{}'::jsonb end,
           'unchanged', coalesce((select own.n from own where own.k = 'unchanged'), 0) + ue.n)
    from o, rc, fh, ue, ff
$function$;
revoke all on function security.admit_now_unit_project_v1(jsonb, uuid, text, uuid[]) from public, anon, authenticated;
comment on function security.admit_now_unit_project_v1(jsonb, uuid, text, uuid[]) is
  'CF-247 s2117: projects one field''s run answer onto a unit of chosen courses: its own receipts and admitted count, its own courses'' writer outcomes and fenced holds (never the cycle-wide counts), and its own unchanged rows and UNCHANGED_EVIDENCE keys.';

-- Admit now: the unit's chosen courses (none for a whole university) and fields travel with its read; its counts carry out_of_scope
select pg_temp.cf_edit_def('security.admit_now_read_v1(uuid)'::regprocedure, 'd67989520c997ed33f1733a5fcf9d1ec',
  array[
$o17$      v := public.admin_ondemand_run_v1(jsonb_build_object('provider_ids', jsonb_build_array(u.provider_id)), array['read', 'admit', 'validate', 'publish'], 'run');$o17$,
$o18$'held', coalesce(o->'held_by_reason', '{}'::jsonb));$o18$,
$o18b$    o := coalesce(v_fields->f, jsonb_build_object('held_by_reason', jsonb_build_object('NOT_READ', null)));$o18b$,
$o18c$+ coalesce((select (y.sources->>(f || ':UNCHANGED_EVIDENCE'))::int from pipeline.mdg_cycles y where y.id = v_cycle), 0),$o18c$],
  array[
$n17$      -- CF-247 s2117 (release 100 §1): the read covers the university; the cycle writes only the unit's chosen courses and fields
      v := public.admin_ondemand_run_v1(jsonb_build_object('provider_ids', jsonb_build_array(u.provider_id),
             'write_scope', jsonb_strip_nulls(jsonb_build_object('course_ids', to_jsonb(u.course_ids),
                              'fields', to_jsonb(array(select fx from unnest(u.fields) fx where fx in ('fees', 'intakes') order by fx))))),
             array['read', 'admit', 'validate', 'publish'], 'run');$n17$,
$n18$'held', coalesce(o->'held_by_reason', '{}'::jsonb),
                            -- CF-247 s2117: the courses of this university read for this field outside the unit's chosen courses
                            'out_of_scope', case when u.course_ids is null then 0 else
                              (select count(distinct g.course_id)
                                 from pipeline.mdg_cycles y cross join lateral jsonb_array_elements_text(coalesce(y.jobs, '[]'::jsonb)) j(job)
                                 join pipeline.reader_job_item_results r on r.job_id::text = j.job and r.status = 'ok'
                                 join pipeline.coverage_course_pages g on g.evidence_id = r.evidence_id and g.status = 'bound'
                                where y.id = v_cycle and coalesce(y.job_domains->>j.job, 'both') in (f, 'both') and not g.course_id = any (u.course_ids)
                                  and case f when 'fees' then jsonb_typeof(r.output->'fee') = 'object' else r.output->>'intake_status' = 'read' end) end);$n18$,
$n18b$    o := coalesce(v_fields->f, jsonb_build_object('held_by_reason', jsonb_build_object('NOT_READ', null)));
    -- CF-247 s2117 (release 100 §1; QA 11:13): a unit of chosen courses is answered for its own courses only (a run joined by another request
    -- may write more): its receipts, and so its filled and replaced counts, are those of its own courses
    -- QA HOLD 21 Dec 14:47: its fenced holds too are its own courses' (kept by course and field in the cycle report), never the shared count
    if u.course_ids is not null then o := security.admit_now_unit_project_v1(o, v_cycle, f, u.course_ids); end if;$n18b$,
$n18c$+ case when u.course_ids is null then coalesce((select (y.sources->>(f || ':UNCHANGED_EVIDENCE'))::int from pipeline.mdg_cycles y where y.id = v_cycle), 0)
                                                else 0 end,  -- CF-247 s2117 (QA HOLD 21 Dec 16:22): a unit of chosen courses counts its own keys (admit_now_unit_project_v1)$n18c$]);

select pg_temp.cf_edit_def('security.admit_now_zero_v1()'::regprocedure, '5a1b3c78780c00215bc060d621187e6f',
  array[$o19$'{"read": 0, "filled": 0, "replaced": 0, "unchanged": 0, "failed": 0, "held": {}}'$o19$],
  array[$n19$'{"read": 0, "filled": 0, "replaced": 0, "unchanged": 0, "failed": 0, "held": {}, "out_of_scope": 0}'$n19$]);

select pg_temp.cf_edit_def('security.admit_now_add_v1(jsonb,jsonb)'::regprocedure, '43d2aa0a3d6de42cb6f7ea7c796d3bb8',
  array[$o20$    'failed', coalesce((a->>'failed')::int, 0) + coalesce((b->>'failed')::int, 0),$o20$],
  array[$n20$    'failed', coalesce((a->>'failed')::int, 0) + coalesce((b->>'failed')::int, 0),
    'out_of_scope', coalesce((a->>'out_of_scope')::int, 0) + coalesce((b->>'out_of_scope')::int, 0),  -- CF-247 s2117$n20$]);

-- attribution (QA 11:13): the ledger for cycles that keep one. An older cycle is credited only through a row-linked writer record: a fee row whose
-- notes name one of the cycle's jobs (the reader-job fee writer writes them) and whose time falls between the cycle's start and its admission,
-- or an intake row in the cycle's own autoswitch receipts. Anything else is not credited (attribution unknown), never guessed from shared evidence.
create or replace view pipeline.mdg_cycle_admitted_rows_v1 as
 with jobs as (
   select cy.id as cycle_id, cy.started_at, cy.admitted_at, j.job_id, coalesce(cy.job_domains->>(j.job_id::text), 'both') as dom
     from pipeline.mdg_cycles cy
     cross join lateral (select case when (x.value #>> '{}') ~ '^[0-9a-f-]{36}$' then (x.value #>> '{}')::uuid end as job_id
                           from jsonb_array_elements(cy.jobs) x(value)) j
    where coalesce(cy.report->>'writes_ledger', '') <> 'true' and j.job_id is not null
 )
 select w.cycle_id, w.domain, w.row_id, w.course_id
   from pipeline.mdg_cycle_writes w
   join pipeline.mdg_cycles cy on cy.id = w.cycle_id and cy.report->>'writes_ledger' = 'true'
 union
 select distinct jb.cycle_id, 'fees'::text as domain, f.id as row_id, f.course_id
   from jobs jb
   join pipeline.reader_job_items i on i.job_id = jb.job_id and i.status = 'ok' and i.receipt = 'result'
   join catalogue.course_fees f on f.evidence_id = i.evidence_id and f.status = 'active'
                                and f.notes like 'reader container job ' || jb.job_id::text || ' %'
                                and f.last_verified_at >= jb.started_at and f.last_verified_at <= coalesce(jb.admitted_at, now())
  where jb.dom in ('fees', 'both')
 union
 select distinct rc.native_cycle_id as cycle_id, 'intakes'::text as domain, ci.id as row_id, ci.course_id
   from pipeline.mapping_autoswitch_cycle_receipts rc
   join pipeline.mdg_cycles cy on cy.id = rc.native_cycle_id and coalesce(cy.report->>'writes_ledger', '') <> 'true'
   join catalogue.course_intakes ci on ci.id = rc.row_id and ci.status = 'active';
comment on view pipeline.mdg_cycle_admitted_rows_v1 is 'CF-247 s2117: the rows a controller cycle wrote: from pipeline.mdg_cycle_writes for cycles whose report says writes_ledger; for older cycles only row-linked writes (fee rows naming the cycle''s job, written between its start and admission; intake rows in its autoswitch receipts).';

-- read-back
do $rb$
declare a text := pg_get_functiondef('security.mdg_cycle_admit_v1(uuid)'::regprocedure);
        s text := pg_get_functiondef('security.ondemand_start_one_v1(uuid,uuid)'::regprocedure);
        r text := pg_get_functiondef('security.admit_now_read_v1(uuid)'::regprocedure);
        o text := pg_get_functiondef('public.admin_ondemand_run_v1(jsonb,text[],text)'::regprocedure);
        v text := pg_get_viewdef('pipeline.mdg_cycle_admitted_rows_v1'::regclass);
        u0 uuid := gen_random_uuid();
begin
  if strpos(a, 'reader_job_admit_fees_governed_v2') = 0 or strpos(a, 'reader_job_admit_intakes_governed_v2') = 0 or strpos(a, 'insert into pipeline.mdg_cycle_writes') = 0
     or strpos(a, '''writes_ledger'', true') = 0 or strpos(a, 'ondemand_write_scope_allows_v1') = 0 then
    raise exception 's2117 read-back: the cycle admit does not keep to the write scope'; end if;
  if strpos(s, 'ondemand_run_write_scope_join_v1') = 0 or strpos(s, '''write_scope'', security.ondemand_write_scope_v1(q.scope, q.provider_ids, p_provider)') = 0 then
    raise exception 's2117 read-back: the run start does not record the write scope'; end if;
  if strpos(r, '''write_scope'', jsonb_strip_nulls') = 0 or strpos(r, '''out_of_scope''') = 0 then
    raise exception 's2117 read-back: Admit now does not send its write scope'; end if;
  if strpos(o, 'security.ondemand_write_scope_v1(p_scope, v_providers)') = 0 then raise exception 's2117 read-back: the request does not check its write scope'; end if;
  if strpos(v, 'mdg_cycle_writes') = 0 or strpos(v, 'writes_ledger') = 0 then raise exception 's2117 read-back: the attribution view does not read the ledger'; end if;
  if security.ondemand_write_scope_v1('{"provider_ids": []}'::jsonb, '{}'::uuid[]) is not null then raise exception 's2117 read-back: no write scope is not unlimited'; end if;
  if security.ondemand_write_scope_merge_v1('{"fields": ["fees"]}'::jsonb, null) is not null then raise exception 's2117 read-back: an unlimited join does not unlimit'; end if;
  if (security.admit_now_add_v1('{"out_of_scope": 2}'::jsonb, '{"out_of_scope": 3}'::jsonb)->>'out_of_scope')::int <> 5 then
    raise exception 's2117 read-back: Admit now does not add out_of_scope'; end if;
  if has_function_privilege('authenticated', 'security.reader_job_admit_fees_governed_v2(uuid,text,uuid[])', 'execute')
     or has_function_privilege('authenticated', 'security.ondemand_write_scope_v1(jsonb,uuid[],uuid)', 'execute') then
    raise exception 's2117 read-back: a new function is open to signed-in users'; end if;
  if has_table_privilege('authenticated', 'pipeline.mdg_cycle_writes', 'select') then raise exception 's2117 read-back: the ledger is open to signed-in users'; end if;
  -- QA HOLD 21 Dec 16:22: writer outcomes are kept by course; a unit of chosen courses does not take the cycle-wide unchanged keys
  if strpos(a, '''outcomes'', security.admit_writer_outcomes_v1(v_f #> ''{admit,rows}'')') = 0 or strpos(a, '''outcomes'', security.admit_writer_outcomes_v1(v_i #> ''{admit,rows}'')') = 0 then
    raise exception 's2117 read-back: the cycle report does not keep writer outcomes by course'; end if;
  if strpos(a, '''held'', v_f->''held'', ''counts'', v_f->''admit''->''counts''') = 0 or strpos(a, '''held'', v_i->''held'', ''counts'', v_i->''admit''->''counts''') = 0 then
    raise exception 's2117 read-back: the cycle report lost the writers'' held and counts'; end if;
  if strpos(r, '+ case when u.course_ids is null then coalesce((select (y.sources->>(f || '':UNCHANGED_EVIDENCE''))::int') = 0 then
    raise exception 's2117 read-back: a unit of chosen courses still takes the cycle''s unchanged keys'; end if;
  if security.admit_writer_outcomes_v1(jsonb_build_array(jsonb_build_object('course_id', u0, 'outcome', 'held', 'reason', 'x'),
                                                          jsonb_build_object('course_id', u0, 'outcome', 'held', 'reason', 'x')))
     is distinct from jsonb_build_array(jsonb_build_object('course_id', u0, 'key', 'held:x', 'n', 2)) then
    raise exception 's2117 read-back: writer outcomes are not kept by course and key'; end if;
  if exists (select from security.d74_build_drift_v1()) then raise exception 's2117 read-back: build drift is not empty'; end if;
end $rb$;
