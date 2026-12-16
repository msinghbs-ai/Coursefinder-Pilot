-- CF-247 s1976 Engine-ContainerExecutionBoundary ECB-1 (d74-verified-deadline-duration; Platform Admin approval by name, 16 Dec 2026 14:25 AEDT; 16:03 P0
-- Container First; COORD-S1 #3319 "ECB-1 remainder"). Migration version above every open reservation (173000); COORD-S1 to record it.
-- What (measured live 16 Dec 2026, read only):
--   * security.d74_extra_fields_tick_v1 runs every 4 minutes: 316 runs in 24 h at 34.7 s each (10,957 database seconds).
--   * Its candidate search security.d74_extra_candidates_v1 takes 35 to 75 s. It checks every done fields_v1 job of the look-back (about 4,500) for a closing
--     date through pipeline.reader_job_item_results (about 95,000 result rows, each output read in full), and the mapping qualification for each job twice.
--   * The tick stops picking work 15 s after it starts (its dispatcher safety margin), so a search that long leaves no time: no deadline or duration batch
--     has been written since 11 Dec 2026, although the search finds universities with work now.
-- Change (same answer, in a cheaper order):
--   1. The candidate search checks, in order: the university-level stops once for each university and field; the jobs not yet completed for the field;
--      a closing date read in the job (one result row is enough, looked up through the job's own items); and last the mapping qualification, once for each
--      job. Which jobs are eligible, which job each university and field takes, and the order are unchanged.
--   2. A done job in which the reader read no closing date has nothing for the deadline writer: the tick records it complete for deadlines, as the deadline
--      writer itself does when it finds no structured rows (NO_STRUCTURED_DEADLINE_ROWS), so it is not checked again. The read of a done job does not change.
-- Not changed: the eligibility rules, the stops, the qualification, the writers, the read-backs, the receipts, the dispatcher, any cron or queue.
-- The D74 build key is kept: this release declares its own security.d74_* bodies (rejudge false), as s1959 and s1974.
-- G1: no job. G2: no operational value (the look-back and limits are the existing settings). G3: no consumer object. No catalogue value.
-- Replaces: security.d74_extra_candidates_v1(integer, integer) (live md5 8ef0335ea3f4103f2011793b2b67fa68) and one guarded text edit of
--   security.d74_extra_fields_tick_v1() (live md5 d0f55a7d2f83e707aa2ee0af1c7062ea)
-- Retires: nothing
set local lock_timeout = '5s';  -- fixed: lock wait for the replaced functions

do $g$
begin
  if md5(pg_get_functiondef('security.d74_extra_candidates_v1(integer,integer)'::regprocedure)) <> '8ef0335ea3f4103f2011793b2b67fa68' then raise exception 's1976: security.d74_extra_candidates_v1 is not the reviewed body'; end if;
  if md5(pg_get_functiondef('security.d74_extra_fields_tick_v1()'::regprocedure)) <> 'd0f55a7d2f83e707aa2ee0af1c7062ea' then raise exception 's1976: security.d74_extra_fields_tick_v1 is not the reviewed body'; end if;
end $g$;
-- the answer before the change, to compare after it (the search is read only)
create temp table s1976_before on commit drop as
  select row_number() over () n, c.* from security.d74_extra_candidates_v1(security.d74_reporting_year_v1(), 1000) c;

create or replace function security.d74_extra_candidates_v1(p_year integer, p_limit integer)
 returns table(provider_id uuid, job_id uuid, field text)
 language sql
 stable security definer
 set search_path to ''
as $function$
  with jobs as materialized (  -- s1976: the done fields_v1 jobs of the look-back, one row per job and active university
    select distinct p.id provider_id, j.id job_id, coalesce(j.finished_at, j.created_at) finished_at
      from pipeline.reader_job_manifests m join pipeline.reader_jobs j on j.id = m.job_id
      cross join lateral jsonb_array_elements(m.mappings) map
      join catalogue.providers p on p.id = case when pg_input_is_valid(map->>'provider_id', 'uuid') then (map->>'provider_id')::uuid end
        and p.lifecycle_status = 'active'
     where j.state = 'done' and j.route = 'fields_v1' and m.fee_year = p_year
       and coalesce(j.finished_at, j.created_at) >= now() - make_interval(days => security.pipeline_num_v1('d74.intake_lookback_days', 7)::integer)
  ), gates as materialized (  -- s1976: the university-level checks, once for each university and field
    select u.provider_id, f.field from (select distinct jobs.provider_id from jobs) u cross join (values ('deadline'), ('duration')) f(field)
     where case f.field when 'deadline' then true
             else jsonb_typeof(security.reader_rule_v1(u.provider_id, 'all', 'duration_patterns', null)) = 'array'
                  and jsonb_array_length(security.reader_rule_v1(u.provider_id, 'all', 'duration_patterns', null)) > 0 end
       and security.d74_write_stop_v1(u.provider_id, f.field, p_year) is null and security.engine_pick_ok_v1(u.provider_id)  /* s1888 Engine control */  -- CF-247 PR N: a pending read-back gates nothing; only the stop rule
  ), open_pairs as materialized (  -- s1976: a job not yet completed for the field, of a university that passed
    select jobs.provider_id, jobs.job_id, g.field, jobs.finished_at from jobs join gates g on g.provider_id = jobs.provider_id
     where not exists (select from pipeline.d74_extra_job_completion c where (c.provider_id, c.job_id, c.field, c.reporting_year) = (jobs.provider_id, jobs.job_id, g.field, p_year))
  ), read_pairs as materialized (  -- s1976: a closing date the reader read, looked up for each job by its own items (one row is enough)
    select o.* from open_pairs o
     where o.field = 'duration'
        or exists (select from (select 1 from pipeline.reader_job_item_results r where r.job_id = o.job_id and r.status = 'ok'
                                   and jsonb_typeof(r.output->'closing_date') = 'object' limit 1) hit)
  ), qualified as materialized (  -- s1976: the mapping qualification, once for each job and university, last
    select q.provider_id, q.job_id from (select distinct read_pairs.provider_id, read_pairs.job_id from read_pairs) q
     where security.d74_job_mapping_qualified_v1(q.provider_id, q.job_id)
  ), eligible as (
    select r.provider_id, r.job_id, r.field, r.finished_at from read_pairs r join qualified q using (provider_id, job_id)
  ), next_per_field as (
    select distinct on (e.provider_id, e.field) e.* from eligible e
      left join lateral (select max(b.created_at) last_job_batch_at from pipeline.d74_field_batches b
                          where (b.reporting_year, b.field, b.provider_id, b.job_id) = (p_year, e.field, e.provider_id, e.job_id)) judged on true
     order by e.provider_id, e.field, judged.last_job_batch_at nulls first, e.finished_at desc, e.job_id
  )
  select e.provider_id, e.job_id, e.field from next_per_field e
    left join lateral (select max(b.created_at) last_batch_at from pipeline.d74_field_batches b
                        where (b.reporting_year, b.field, b.provider_id) = (p_year, e.field, e.provider_id)) activity on true
   order by activity.last_batch_at nulls first, e.finished_at desc, e.provider_id, e.field, e.job_id
   limit greatest(0, least(coalesce(p_limit, 0), security.pipeline_num_v1('d74.extra_jobs_per_tick', 2)::integer))
$function$;
revoke all on function security.d74_extra_candidates_v1(integer, integer) from public, anon, authenticated;

-- 2. the tick records a done job with no closing date read as complete for deadlines, before the search
do $e$
declare d text := replace(pg_get_functiondef('security.d74_extra_fields_tick_v1()'::regprocedure), chr(13), '');
        s_old constant text := $o$  for work in select * from security.d74_extra_candidates_v1(reporting_year,$o$;
        s_new constant text := $n$  -- s1976 ECB-1: a done fields_v1 job of the look-back in which the reader read no closing date has nothing for the deadline writer; it is
  -- recorded complete for deadlines, as the writer records NO_STRUCTURED_DEADLINE_ROWS, so the search does not read it again
  declare s1976_year integer := reporting_year;
  begin
  insert into pipeline.d74_extra_job_completion(provider_id, job_id, field, reporting_year)
  select distinct p.id, j.id, 'deadline', s1976_year
    from pipeline.reader_job_manifests m join pipeline.reader_jobs j on j.id = m.job_id
    cross join lateral jsonb_array_elements(m.mappings) map
    join catalogue.providers p on p.id = case when pg_input_is_valid(map->>'provider_id', 'uuid') then (map->>'provider_id')::uuid end
   where j.state = 'done' and j.route = 'fields_v1' and m.fee_year = s1976_year
     and coalesce(j.finished_at, j.created_at) >= now() - make_interval(days => security.pipeline_num_v1('d74.intake_lookback_days', 7)::integer)
     and not exists (select from pipeline.d74_extra_job_completion c where (c.provider_id, c.job_id, c.field, c.reporting_year) = (p.id, j.id, 'deadline', s1976_year))
     and not exists (select from (select 1 from pipeline.reader_job_item_results r where r.job_id = j.id and r.status = 'ok'
                                    and jsonb_typeof(r.output->'closing_date') = 'object' limit 1) hit)
  on conflict do nothing;
  end;
  for work in select * from security.d74_extra_candidates_v1(reporting_year,$n$;
begin
  if (length(d) - length(replace(d, s_old, ''))) / length(s_old) <> 1 then raise exception 's1976: tick anchor not found once'; end if;
  execute replace(d, s_old, s_new);
end $e$;

-- declare this release's own security.d74_* bodies (as s1959 and s1974): the build key is kept (rejudge false); refuses if the drift holds any other body
do $declare$
declare v_unexpected text;
begin
  select string_agg(fn, ', ' order by fn) into v_unexpected from security.d74_build_drift_v1()
   where fn not like 'd74_extra_candidates_v1(%' and fn not like 'd74_extra_fields_tick_v1(%';
  if v_unexpected is not null then raise exception 's1976: build drift holds bodies this release did not change: %', v_unexpected; end if;
  if exists (select from security.d74_build_drift_v1()) then
    perform security.d74_build_declare_v1('s1976 ECB-1 extra-field candidate search in a cheaper order; no-closing-date jobs recorded complete (same answer); key kept', false);
  end if;
  if exists (select from security.d74_build_drift_v1()) then raise exception 's1976 read-back: build drift is not empty after the declaration'; end if;
end $declare$;

-- read-back
do $rb$
begin
  if pg_get_functiondef('security.d74_extra_candidates_v1(integer,integer)'::regprocedure) !~ 's1976: the mapping qualification, once for each job' then raise exception 's1976 read-back: search not replaced'; end if;
  if pg_get_functiondef('security.d74_extra_fields_tick_v1()'::regprocedure) !~ 's1976 ECB-1' then raise exception 's1976 read-back: tick not changed'; end if;
  -- the same answer, in the same order
  if exists (select n, provider_id, job_id, field from s1976_before
             except select row_number() over (), c.* from security.d74_extra_candidates_v1(security.d74_reporting_year_v1(), 1000) c)
     or (select count(*) from s1976_before) <> (select count(*) from security.d74_extra_candidates_v1(security.d74_reporting_year_v1(), 1000)) then
    raise exception 's1976 read-back: the search gives a different answer';
  end if;
end $rb$;
