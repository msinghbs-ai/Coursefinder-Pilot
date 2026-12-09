-- CF-247 gold1-fix items 1 and 2 (Platform Admin approval by name, 9 Dec 2026 about 22:00 AEDT, in chat: "gold1-fix engine: stop loops and silent
-- stalls"; built by a COORD helper). Generic engine work: no university, host, course, amount or year is written here (Rule 0).
--
-- Item 1, D74 stall. security.d74_intake_candidates_v1 took 12 to 38 s (14.7 s measured at d74.intake_lookback_days = 1, 9 Dec 2026): the planner
-- crossed every active Australian university with every fields_v1 reader job in the look-back (16,377 calls of d74_job_mapping_qualified_v1 to keep
-- 241 pairs), then checked each job's stored rows with d74_active_mapping_v1 inside the row test. The tick's FOR loop runs that whole query before
-- its first 15 s cut-off check, so the tick ended "succeeded" with nothing batched (no intake batch from 10:42 UTC on 9 Dec). The fees and English
-- tick (security.d74_field_candidates_v1, 39.9 s) is the same.
--   Now both candidate functions are keyset scans that stop at n: the universities with a job in the look-back are listed once (one pass over the
--   reader jobs), in the same priority order as before; for each, the one job to judge next is found with the cheap tests first and the stored-row
--   test last, in the job order, stopping at the first job that passes; the scan stops when n jobs are found. Per-university values (the calendar
--   default switch, the input key) are read once per university, not once per row.
--   A tick that has candidates but batches nothing because its time ran out now records that (pipeline.d74_tick_stalls), raises a platform alert
--   (one per tick per hour) and returns status 'timed_out' instead of a plain result.
--
-- Item 2, the same job judged again and again. A (job, field) is judged once for a set of inputs: pipeline.d74_job_judgements keeps, per university,
--   reader job, field and year, the input key the job was last judged with and its outcome. A job that finished (no rows left) or was held is not
--   picked again while its input key is the same; any change to the inputs (mapping state or qualified versions, calendar decisions, reader rule rows,
--   the D74 build, D74 settings) gives a new key and the job is judged again. A pending official-link re-check is still judged first, as before.
--
-- Rule 0 item 7: the country scope the old scans wrote into code is the new list setting d74.countries, seeded from the countries D74 has batched
--   (the same scope as before); no country code is written here.
-- Guards: each live body is md5-checked first (prosrc md5 read 9 Dec 2026 22:30 AEDT). G1: no new job. G2: no new operational value (the look-back,
-- job and batch sizes stay the existing settings; the 15 s cut-off stays a fixed safety margin). G3: no consumer object. No spend. Nothing is dropped
-- or deleted.
-- live md5 before: security.d74_intake_candidates_v1(integer,integer) 3c97e9a8da1b642e1c8890d8f0147e95; security.d74_field_candidates_v1(integer,integer)
--   5d44bcc620549ec8f5dfb462966b5984; security.d74_intakes_tick_v1() a6163047e618864c87bfecee208e12b5; security.d74_fields_tick_v1()
--   5acc1d029eda06d0672cee67172fbc36.
-- Replaces: security.d74_intake_candidates_v1 and security.d74_field_candidates_v1 (same signatures and results, keyset scans),
--   security.d74_intakes_tick_v1 and security.d74_fields_tick_v1 (record each judging pass and a timed-out tick)
-- Retires: nothing
set local lock_timeout = '5s';  -- fixed: lock wait for the table and function replaces

do $do$
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.d74_intake_candidates_v1(integer,integer)'::regprocedure) <> '3c97e9a8da1b642e1c8890d8f0147e95' then
    raise exception 'gold1-fix: security.d74_intake_candidates_v1 is not the expected live body';
  end if;
  if (select md5(prosrc) from pg_proc where oid = 'security.d74_field_candidates_v1(integer,integer)'::regprocedure) <> '5d44bcc620549ec8f5dfb462966b5984' then
    raise exception 'gold1-fix: security.d74_field_candidates_v1 is not the expected live body';
  end if;
  if (select md5(prosrc) from pg_proc where oid = 'security.d74_intakes_tick_v1()'::regprocedure) <> 'a6163047e618864c87bfecee208e12b5' then
    raise exception 'gold1-fix: security.d74_intakes_tick_v1 is not the expected live body';
  end if;
  if (select md5(prosrc) from pg_proc where oid = 'security.d74_fields_tick_v1()'::regprocedure) <> '5acc1d029eda06d0672cee67172fbc36' then
    raise exception 'gold1-fix: security.d74_fields_tick_v1 is not the expected live body';
  end if;
end
$do$;

-- Rule 0 item 7: the countries D74 judges are a setting, not a code written into the candidate scans (the value keeps today's scope)
insert into pipeline.platform_toolset_settings(toolset_key,key,label,help,kind,value,min_value,max_value,unit,section,used_by,sort,reason)
values ('pipeline','d74.countries','Verified admission (D74): countries',
        'Countries whose universities the D74 intake, fee and English ticks judge reader jobs for. Changed here with a reason; no country is written into code.',
        'list',(select coalesce(jsonb_agg(c.iso_alpha2 order by c.iso_alpha2),'[]'::jsonb) from ref.countries c
                 where c.id in (select p.country_id from catalogue.providers p join pipeline.d74_field_batches b on b.provider_id=p.id)),
        null,null,'countries','D74','security.d74_intake_candidates_v1, security.d74_field_candidates_v1',3599,'CF-247 gold1-fix item 1 (Rule 0 item 7)')
on conflict (toolset_key,key) do nothing;

do $do$
begin
  if jsonb_array_length(coalesce(security.toolset_setting('pipeline', 'd74.countries'), '[]'::jsonb)) = 0 then
    raise exception 'gold1-fix: setting d74.countries is empty; D74 would judge no university';
  end if;
end
$do$;

create table if not exists pipeline.d74_job_judgements (
  provider_id uuid not null,
  job_id uuid not null,
  field text not null check (field in ('intakes','fees','english')),
  reporting_year integer not null,
  inputs_key text not null,
  outcome text not null check (outcome in ('batched','complete','held','busy')),
  reason text,
  batch_id uuid,
  passes integer not null default 1,
  first_judged_at timestamptz not null default now(),
  last_judged_at timestamptz not null default now(),
  primary key (provider_id, job_id, field, reporting_year)
);
comment on table pipeline.d74_job_judgements is 'CF-247 gold1-fix item 2: each D74 reader job judged per university, field and reporting year, with the input key it was last judged with (mapping state, calendar decisions, reader rule rows, D74 build and settings) and the outcome. A job that finished or was held is not picked again while its input key is unchanged. Written by security.d74_job_judged_v1 from the D74 ticks.';
alter table pipeline.d74_job_judgements enable row level security;
revoke all on table pipeline.d74_job_judgements from public, anon, authenticated;

create table if not exists pipeline.d74_tick_stalls (
  id bigint generated always as identity primary key,
  tick text not null,
  at timestamptz not null default now(),
  candidates integer not null,
  batched integer not null,
  readbacks integer not null,
  elapsed_ms integer not null,
  detail jsonb not null default '{}'::jsonb
);
comment on table pipeline.d74_tick_stalls is 'CF-247 gold1-fix item 1: a D74 tick that had work but batched nothing because its time ran out. Each row raises one platform alert per tick per hour (security.d74_tick_stall_v1); a tick that batches is not recorded here.';
alter table pipeline.d74_tick_stalls enable row level security;
revoke all on table pipeline.d74_tick_stalls from public, anon, authenticated;

-- the D74 build: every D74 function body, so a changed judge re-opens the jobs it judged
create or replace function security.d74_build_key_v1() returns text
language sql stable security definer set search_path to '' as $fn$
  select md5(coalesce(string_agg(p.proname || ':' || md5(p.prosrc), ',' order by p.proname, p.oid), '') || '|' || coalesce(security.pilot_write_validator_md5_v1(), '-'))
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'security' and p.proname like 'd74\_%'
$fn$;
revoke all on function security.d74_build_key_v1() from public, anon, authenticated, service_role;

-- the inputs a job's verdicts depend on, per university and field (the job's own mapping version is fixed by its manifest)
create or replace function security.d74_job_inputs_key_v1(p_provider uuid, p_field text, p_year integer, p_build text default null) returns text
language sql stable security definer set search_path to '' as $fn$
  select md5(concat_ws('|', p_field, p_year::text,
    (select coalesce(string_agg(s.module || ':' || coalesce(s.active_version::text, '-') || ':' || coalesce(s.updated_at::text, '-'), ',' order by s.module), '-')
       from pipeline.mapping_module_state s where s.provider_id = p_provider),
    (select coalesce(string_agg(v.version::text || ':' || v.state || ':' || coalesce(v.qualified_at::text, '-'), ',' order by v.version), '-')
       from pipeline.uni_adapter_mapping_versions v where v.provider_id = p_provider and v.state in ('qualified', 'active')),
    (select count(*)::text || ':' || coalesce(max(c.decided_at)::text, '-') || ':' || coalesce(max(c.approved_at)::text, '-') || ':' || coalesce(max(c.withdrawn_at)::text, '-')
       from pipeline.calendar_qualify_decisions c where c.provider_id = p_provider),
    (select md5(coalesce(string_agg(r.id::text || ':' || coalesce(r.state, '') || ':' || coalesce(r.retired_at::text, ''), ',' order by r.id), ''))
       from pipeline.reader_rules r where r.field in (p_field, 'all') and (r.provider_id is null or r.provider_id = p_provider)),
    (select coalesce(max(s.updated_at)::text, '-') from pipeline.platform_toolset_settings s where s.toolset_key = 'pipeline' and s.key like 'd74.%'),
    coalesce(p_build, security.d74_build_key_v1())))
$fn$;
revoke all on function security.d74_job_inputs_key_v1(uuid,text,integer,text) from public, anon, authenticated, service_role;

-- one judging pass of a job, recorded with its input key
create or replace function security.d74_job_judged_v1(p_provider uuid, p_job uuid, p_field text, p_year integer, p_result jsonb, p_key text)
returns text language plpgsql security definer set search_path to '' as $fn$
declare v_outcome text := case
    when p_result->>'state' = 'busy' then 'busy'
    when p_result->>'reason' in ('NO_STRUCTURED_INTAKE_ROWS', 'NO_STRUCTURED_FEE_ROWS', 'NO_STRUCTURED_IELTS_ROWS') then 'complete'
    when p_result->>'state' = 'held' and p_result->>'reason' is distinct from 'PRIOR_D57_BATCH_PENDING_OR_STOPPED' then 'held'
    else 'batched' end;
begin
  insert into pipeline.d74_job_judgements as j (provider_id, job_id, field, reporting_year, inputs_key, outcome, reason, batch_id)
  values (p_provider, p_job, p_field, p_year, p_key, v_outcome, p_result->>'reason',
          case when pg_input_is_valid(coalesce(p_result->>'batch_id', p_result->>'id'), 'uuid') then coalesce(p_result->>'batch_id', p_result->>'id')::uuid end)
  on conflict (provider_id, job_id, field, reporting_year) do update
     set outcome = excluded.outcome, reason = excluded.reason, batch_id = coalesce(excluded.batch_id, j.batch_id), last_judged_at = now(),
         passes = case when j.inputs_key = excluded.inputs_key then j.passes + 1 else 1 end, inputs_key = excluded.inputs_key;
  return v_outcome;
end $fn$;
revoke all on function security.d74_job_judged_v1(uuid,uuid,text,integer,jsonb,text) from public, anon, authenticated, service_role;

-- true when the job is not to be judged again: finished or held with the same inputs (an older finish with no key counts as finished, as before)
create or replace function security.d74_job_settled_v1(p_provider uuid, p_job uuid, p_field text, p_year integer, p_key text) returns boolean
language sql stable security definer set search_path to '' as $fn$
  select coalesce((select j.inputs_key = p_key and j.outcome in ('complete', 'held')
                     from pipeline.d74_job_judgements j where (j.provider_id, j.job_id, j.field, j.reporting_year) = (p_provider, p_job, p_field, p_year)),
                  case when p_field = 'intakes'
                       then exists (select from pipeline.d74_intake_job_completion c where (c.provider_id, c.job_id, c.reporting_year) = (p_provider, p_job, p_year))
                       else exists (select from pipeline.d74_field_job_completion c where (c.provider_id, c.job_id, c.field, c.reporting_year) = (p_provider, p_job, p_field, p_year)) end)
$fn$;
revoke all on function security.d74_job_settled_v1(uuid,uuid,text,integer,text) from public, anon, authenticated, service_role;

-- a tick that had work and batched nothing because its time ran out: recorded and alerted (one alert per tick per hour)
create or replace function security.d74_tick_stall_v1(p_tick text, p_candidates integer, p_batched integer, p_readbacks integer, p_started timestamptz, p_detail jsonb)
returns void language plpgsql security definer set search_path to '' as $fn$
declare v_ms integer := round(extract(epoch from clock_timestamp() - p_started) * 1000)::integer;
begin
  insert into pipeline.d74_tick_stalls (tick, candidates, batched, readbacks, elapsed_ms, detail)
  values (p_tick, coalesce(p_candidates, 0), coalesce(p_batched, 0), coalesce(p_readbacks, 0), v_ms, coalesce(p_detail, '{}'::jsonb));
  perform security.platform_alerts_add_v1(null, 'd74_tick_timed_out:' || p_tick, 'raised', 'warning',
    '[StudySearch] ' || p_tick || ' ran out of time and batched nothing',
    p_tick || ' had ' || coalesce(p_candidates, 0) || ' job(s) to judge but its time ran out after ' || v_ms || ' ms with nothing batched ('
      || coalesce(p_readbacks, 0) || ' read-back(s) checked). See pipeline.d74_tick_stalls.',
    'd74-tick-timeout:' || p_tick || ':' || to_char(date_trunc('hour', now(), 'UTC'), 'YYYYMMDDHH24'));
end $fn$;
revoke all on function security.d74_tick_stall_v1(text,integer,integer,integer,timestamptz,jsonb) from public, anon, authenticated, service_role;

create or replace function security.d74_intake_candidates_v1(p_year integer, p_limit integer)
 returns table(provider_id uuid, job_id uuid, priority_rank integer)
 language plpgsql stable security definer set search_path to ''
as $fn$
declare
  v_limit integer := greatest(0, least(coalesce(p_limit, 0), security.pipeline_num_v1('d74.intake_jobs_per_tick', 2)::integer));
  v_since timestamptz := now() - make_interval(days => security.pipeline_num_v1('d74.intake_lookback_days', 7)::integer);
  v_build text;
  v_found integer := 0;
  v_key text;
  v_default boolean;
  v_job uuid;
  v_pids uuid[];
  v_jobs uuid[];
  v_fins timestamptz[];
  v_countries text[] := array(select jsonb_array_elements_text(coalesce(security.toolset_setting('pipeline', 'd74.countries'), '[]'::jsonb)));  -- Rule 0 item 7
  uni record;
begin
  if v_limit = 0 then return; end if;
  -- gold1-fix item 1: one pass over the reader jobs in the look-back; each job's universities are read once from its manifest
  select coalesce(array_agg(x.pid), '{}'), coalesce(array_agg(x.jid), '{}'), coalesce(array_agg(x.fin), '{}') into v_pids, v_jobs, v_fins
    from (select distinct (map->>'provider_id')::uuid pid, j.id jid, coalesce(j.finished_at, j.created_at) fin
            from pipeline.reader_jobs j
            join pipeline.reader_job_manifests manifest on manifest.job_id = j.id and manifest.fee_year = p_year
            cross join lateral jsonb_array_elements(case when jsonb_typeof(manifest.mappings) = 'array' then manifest.mappings else '[]'::jsonb end) map
           where j.route = 'fields_v1' and j.state = 'done' and coalesce(j.finished_at, j.created_at) >= v_since
             and pg_input_is_valid(map->>'provider_id', 'uuid')) x;
  if cardinality(v_pids) = 0 then return; end if;
  v_build := security.d74_build_key_v1();
  -- the universities with a job in the look-back, in the existing priority order
  for uni in
    select u.* from (
      select p.id pid, priority.priority_rank rnk,
             (select b.created_at from pipeline.d74_field_batches b where (b.reporting_year, b.field, b.provider_id) = (p_year, 'intakes', p.id)
               order by b.created_at desc limit 1) last_batch_at
        from (select distinct x.pid from unnest(v_pids) x(pid)) r
        join catalogue.providers p on p.id = r.pid and p.lifecycle_status = 'active'
        join ref.countries c on c.id = p.country_id and c.iso_alpha2 = any (v_countries)
        join ref.provider_types t on t.id = p.provider_type_id and t.code in ('university', 'university_college')
        left join pipeline.d74_intake_priority priority on priority.provider_id = p.id
       where not exists (select from pipeline.d74_field_batches b where b.provider_id = p.id and b.field = 'intakes'
                           and b.reporting_year = p_year and b.state = 'awaiting_readback')) u
     order by (u.last_batch_at is null and u.rnk is not null) desc, u.last_batch_at nulls first, u.rnk nulls last, u.pid
  loop
    v_key := security.d74_job_inputs_key_v1(uni.pid, 'intakes', p_year, v_build);
    v_default := coalesce(security.d74_active_mapping_v1(uni.pid, 'intakes')->'calendar'->>'default_intakes', '') = 'true';  -- s1767 (D80)
    -- the one job to judge next: a pending official-link re-check first, then a job never judged, then the job judged longest ago; newest first
    -- among equals (PR-A A6). The other tests run after the order is set, job by job, and stop at the first job that passes.
    v_job := null;
    select cand.jid into v_job from (
      select u.jid, u.fin,
             security.d74_official_link_recheck_ready_v1(uni.pid, u.jid, p_year, 'intakes') ready,
             (select max(b.created_at) from pipeline.d74_field_batches b
               where (b.reporting_year, b.field, b.provider_id, b.job_id) = (p_year, 'intakes', uni.pid, u.jid)) last_job_batch_at
        from unnest(v_pids, v_jobs, v_fins) u(pid, jid, fin)
       where u.pid = uni.pid
       order by ready desc, last_job_batch_at nulls first, u.fin desc, u.jid
      offset 0) cand
     where security.d74_job_mapping_qualified_v1(uni.pid, cand.jid)  -- s1811 (item 9): only jobs on a qualified or active mapping version
       and (cand.ready or not security.d74_job_settled_v1(uni.pid, cand.jid, 'intakes', p_year, v_key))  -- gold1-fix item 2
       and exists (select from pipeline.reader_job_item_results r where r.job_id = cand.jid and r.status = 'ok'
                     and (v_default or case when jsonb_typeof(r.output->'intakes') = 'array' then jsonb_array_length(r.output->'intakes') > 0 else false end))
     limit 1;
    if v_job is not null then
      provider_id := uni.pid; job_id := v_job; priority_rank := uni.rnk;
      return next;
      v_found := v_found + 1;
      exit when v_found >= v_limit;
    end if;
  end loop;
end $fn$;

create or replace function security.d74_field_candidates_v1(p_year integer, p_limit integer)
 returns table(provider_id uuid, job_id uuid, field text)
 language plpgsql stable security definer set search_path to ''
as $fn$
declare
  v_limit integer := greatest(0, least(coalesce(p_limit, 0), security.pipeline_num_v1('d74.field_jobs_per_tick', 2)::integer));
  v_since timestamptz := now() - make_interval(days => security.pipeline_num_v1('d74.intake_lookback_days', 7)::integer);
  v_build text;
  v_found integer := 0;
  v_key text;
  v_job uuid;
  v_pids uuid[];
  v_jobs uuid[];
  v_fins timestamptz[];
  v_countries text[] := array(select jsonb_array_elements_text(coalesce(security.toolset_setting('pipeline', 'd74.countries'), '[]'::jsonb)));  -- Rule 0 item 7
  pair record;
begin
  if v_limit = 0 then return; end if;
  -- gold1-fix item 1: one pass over the reader jobs in the look-back; each job's universities are read once from its manifest
  select coalesce(array_agg(x.pid), '{}'), coalesce(array_agg(x.jid), '{}'), coalesce(array_agg(x.fin), '{}') into v_pids, v_jobs, v_fins
    from (select distinct (map->>'provider_id')::uuid pid, j.id jid, coalesce(j.finished_at, j.created_at) fin
            from pipeline.reader_jobs j
            join pipeline.reader_job_manifests manifest on manifest.job_id = j.id and manifest.fee_year = p_year
            cross join lateral jsonb_array_elements(case when jsonb_typeof(manifest.mappings) = 'array' then manifest.mappings else '[]'::jsonb end) map
           where j.route = 'fields_v1' and j.state = 'done' and coalesce(j.finished_at, j.created_at) >= v_since
             and pg_input_is_valid(map->>'provider_id', 'uuid')) x;
  if cardinality(v_pids) = 0 then return; end if;
  v_build := security.d74_build_key_v1();
  -- each (university, field) with a job in the look-back, in the existing priority order
  for pair in
    select x.* from (
      select p.id pid, f.fld, f.okey, priority.priority_rank rnk,
             (select b.created_at from pipeline.d74_field_batches b where (b.reporting_year, b.field, b.provider_id) = (p_year, f.fld, p.id)
               order by b.created_at desc limit 1) last_batch_at
        from (select distinct x.pid from unnest(v_pids) x(pid)) r
        join catalogue.providers p on p.id = r.pid and p.lifecycle_status = 'active'
        join ref.countries country on country.id = p.country_id and country.iso_alpha2 = any (v_countries)
        join ref.provider_types typ on typ.id = p.provider_type_id and typ.code in ('university', 'university_college')
        left join pipeline.d74_intake_priority priority on priority.provider_id = p.id
        cross join (values ('fees', 'fee'), ('english', 'ielts')) f(fld, okey)
       where not exists (select from pipeline.d74_field_batches b where b.provider_id = p.id and b.field = f.fld
                           and b.reporting_year = p_year and b.state = 'awaiting_readback')) x
     order by case
         when x.last_batch_at is not null then 3
         when x.rnk is not null then 0
         when x.fld = 'fees' and exists (select from pipeline.mapping_module_state m
           where m.provider_id = x.pid and m.module = 'intakes' and m.active_version is not null)
           and not exists (select from pipeline.mapping_module_state m
             where m.provider_id = x.pid and m.module = 'fees' and m.active_version is not null) then 1
         else 2 end,
       x.last_batch_at nulls first, x.rnk nulls last, (x.fld = 'fees') desc, x.pid, x.fld
  loop
    v_key := security.d74_job_inputs_key_v1(pair.pid, pair.fld, p_year, v_build);
    v_job := null;
    select cand.jid into v_job from (
      select u.jid, u.fin, security.d74_official_link_recheck_ready_v1(pair.pid, u.jid, p_year, pair.fld) ready
        from unnest(v_pids, v_jobs, v_fins) u(pid, jid, fin)
       where u.pid = pair.pid
       order by ready desc, u.fin desc, u.jid
      offset 0) cand
     where security.d74_job_mapping_qualified_v1(pair.pid, cand.jid)  -- s1811 (item 9): only jobs on a qualified or active mapping version
       and (cand.ready or not security.d74_job_settled_v1(pair.pid, cand.jid, pair.fld, p_year, v_key))  -- gold1-fix item 2
       and exists (select from pipeline.reader_job_item_results r where r.job_id = cand.jid and r.status = 'ok'
                     and jsonb_typeof(r.output->pair.okey) = 'object')
     limit 1;
    if v_job is not null then
      provider_id := pair.pid; job_id := v_job; field := pair.fld;
      return next;
      v_found := v_found + 1;
      exit when v_found >= v_limit;
    end if;
  end loop;
end $fn$;

create or replace function security.d74_intakes_tick_v1()
 returns jsonb
 language plpgsql
 security definer
 set search_path to ''
as $fn$
declare
  candidate record;
  result jsonb;
  checked jsonb:='[]'::jsonb;
  admissions jsonb:='[]'::jsonb;
  qualification text;
  reporting_year integer:=extract(year from (now() at time zone 'Australia/Melbourne'))::integer
    +security.pipeline_num_v1('d74.intake_reporting_year_ahead',1)::integer;
  started timestamptz:=clock_timestamp();
  cutoff timestamptz:=clock_timestamp()+interval '15 seconds'; -- fixed: dispatcher time-out safety margin
  build text;
  candidates integer:=0;
  timed_out boolean:=false;
begin
  if not pg_try_advisory_xact_lock(hashtext('d74-intakes-tick')) then return jsonb_build_object('busy',true); end if;
  select q.validator_md5 into qualification from pipeline.pilot_write_validator_qualifications q
    where q.verdict='pass' order by q.id desc limit 1;
  if qualification is distinct from security.pilot_write_validator_md5_v1() then
    return jsonb_build_object('status','held','reason','VALIDATOR_QUALIFICATION_REQUIRED');
  end if;
  for candidate in select b.id from pipeline.d74_field_batches b where b.field='intakes' and b.state='awaiting_readback'
    order by b.last_readback_at nulls first,b.created_at
    limit security.pipeline_num_v1('d74.intake_readback_batches',2)::integer
  loop
    exit when clock_timestamp()>=cutoff;
    checked:=checked||jsonb_build_array(security.d74_validate_pending_v1(candidate.id,
      security.pipeline_num_v1('d74.intake_readbacks_per_batch',20)::integer));
  end loop;
  build:=security.d74_build_key_v1();
  for candidate in select * from security.d74_intake_candidates_v1(reporting_year,
    security.pipeline_num_v1('d74.intake_jobs_per_tick',2)::integer) loop
    candidates:=candidates+1;
    if clock_timestamp()>=cutoff then timed_out:=true; exit; end if;
    result:=security.d74_intake_batch_v1(candidate.provider_id,candidate.job_id,reporting_year,
      security.pipeline_num_v1('d74.intake_rows_per_batch',40)::integer);
    if result->>'reason'='NO_STRUCTURED_INTAKE_ROWS' then
      insert into pipeline.d74_intake_job_completion(provider_id,job_id,reporting_year)
        values(candidate.provider_id,candidate.job_id,reporting_year) on conflict do nothing;
    end if;
    -- gold1-fix item 2: the pass is recorded with the inputs it was judged on
    perform security.d74_job_judged_v1(candidate.provider_id,candidate.job_id,'intakes',reporting_year,result,
      security.d74_job_inputs_key_v1(candidate.provider_id,'intakes',reporting_year,build));
    admissions:=admissions||jsonb_build_array(result||jsonb_build_object('provider_id',candidate.provider_id,'job_id',candidate.job_id));
  end loop;
  -- gold1-fix item 1: work found, nothing batched, time ran out: recorded and alerted, never a plain result
  if timed_out and jsonb_array_length(admissions)=0 then
    perform security.d74_tick_stall_v1('d74-verified-intakes',candidates,0,jsonb_array_length(checked),started,
      jsonb_build_object('reporting_year',reporting_year));
    return jsonb_build_object('status','timed_out','admissions',admissions,'checked',checked,'candidates',candidates);
  end if;
  return jsonb_build_object('admissions',admissions,'checked',checked);
end $fn$;

create or replace function security.d74_fields_tick_v1()
 returns jsonb
 language plpgsql
 security definer
 set search_path to ''
as $fn$
declare
  work record;
  result jsonb;
  admissions jsonb:='[]';
  checked jsonb:='[]';
  qualified_hash text;
  reporting_year integer:=extract(year from (now() at time zone 'Australia/Melbourne'))::integer
    +security.pipeline_num_v1('d74.intake_reporting_year_ahead',1)::integer;
  batch_size integer:=security.pipeline_num_v1('d74.field_rows_per_batch',40)::integer;
  started timestamptz:=clock_timestamp();
  cutoff timestamptz:=clock_timestamp()+interval '15 seconds'; -- fixed: dispatcher time-out safety margin
  build text;
  candidates integer:=0;
  timed_out boolean:=false;
begin
  if not pg_try_advisory_xact_lock(hashtext('d74-fields-tick')) then return jsonb_build_object('busy',true); end if;
  select q.validator_md5 into qualified_hash from pipeline.pilot_write_validator_qualifications q
    where q.verdict='pass' order by q.id desc limit 1;
  if qualified_hash is distinct from security.pilot_write_validator_md5_v1() then
    return jsonb_build_object('status','held','reason','VALIDATOR_QUALIFICATION_REQUIRED');
  end if;
  for work in select b.id from pipeline.d74_field_batches b
    where b.field in ('fees','english') and b.state='awaiting_readback'
    order by b.last_readback_at nulls first,b.created_at
    limit security.pipeline_num_v1('d74.field_readback_batches',2)::integer
  loop
    exit when clock_timestamp()>=cutoff;
    checked:=checked||jsonb_build_array(security.d74_validate_pending_v1(work.id,
      security.pipeline_num_v1('d74.field_readbacks_per_batch',20)::integer));
  end loop;
  build:=security.d74_build_key_v1();
  for work in select * from security.d74_field_candidates_v1(reporting_year,
        security.pipeline_num_v1('d74.field_jobs_per_tick',2)::integer)
  loop
    candidates:=candidates+1;
    if clock_timestamp()>=cutoff then timed_out:=true; exit; end if;
    result:=case work.field when 'fees' then security.d74_fee_batch_v1(work.provider_id,work.job_id,reporting_year,batch_size)
      else security.d74_english_batch_v1(work.provider_id,work.job_id,reporting_year,batch_size) end;
    if result->>'reason' in ('NO_STRUCTURED_FEE_ROWS','NO_STRUCTURED_IELTS_ROWS') then
      insert into pipeline.d74_field_job_completion(provider_id,job_id,field,reporting_year)
        values(work.provider_id,work.job_id,work.field,reporting_year) on conflict do nothing;
    end if;
    -- gold1-fix item 2: the pass is recorded with the inputs it was judged on
    perform security.d74_job_judged_v1(work.provider_id,work.job_id,work.field,reporting_year,result,
      security.d74_job_inputs_key_v1(work.provider_id,work.field,reporting_year,build));
    admissions:=admissions||jsonb_build_array(result||jsonb_build_object(
      'provider_id',work.provider_id,'job_id',work.job_id,'field',work.field));
  end loop;
  -- gold1-fix item 1: work found, nothing batched, time ran out: recorded and alerted, never a plain result
  if timed_out and jsonb_array_length(admissions)=0 then
    perform security.d74_tick_stall_v1('d74-verified-fees-english',candidates,0,jsonb_array_length(checked),started,
      jsonb_build_object('reporting_year',reporting_year));
    return jsonb_build_object('status','timed_out','admissions',admissions,'checked',checked,'candidates',candidates);
  end if;
  return jsonb_build_object('admissions',admissions,'checked',checked);
end $fn$;
